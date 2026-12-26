"""Run on TrueNAS via stdin. Certificate keys never leave the NAS."""

import asyncio
import re
import socket
import ssl
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timedelta, timezone

import aiohttp
from cryptography import x509
from cryptography.hazmat.primitives import serialization
from truenas_api_client import Client


async def tailscale(client, command):
    # Use the TrueNAS app console: truenas_admin cannot access docker.sock.
    container, = client.call('app.container_console_choices', 'tailscale')
    options = dict(app_name='tailscale', container_id=container, command='/bin/sh')
    connector = aiohttp.UnixConnector(path='/var/run/middleware/middlewared.sock')
    async with aiohttp.ClientSession(connector=connector) as session:
        async with session.ws_connect('http://localhost/_shell') as ws:
            token = client.call('auth.generate_token', 30, {}, True, True)
            await ws.send_json(dict(token=token, options=options))
            if (await ws.receive_json(timeout=10))['msg'] != 'connected':
                raise RuntimeError('TrueNAS app console login failed')
            await ws.send_bytes(f'tailscale {command}; exit\n'.encode())
            output = bytearray()
            async for msg in ws:
                if msg.type == aiohttp.WSMsgType.BINARY:
                    output.extend(msg.data)
            return bytes(output).replace(b'\r', b'')


def verify_ui(host, port, cert):
    context = ssl.create_default_context()
    with socket.create_connection(('127.0.0.1', port), timeout=3) as conn:
        with context.wrap_socket(conn, server_hostname=host) as tls:
            if tls.getpeercert(binary_form=True) != cert.public_bytes(serialization.Encoding.DER):
                raise RuntimeError('UI is serving a different certificate')
            tls.sendall(f'GET /ui/ HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n'.encode())
            if not tls.makefile('rb').readline().startswith(b'HTTP/1.1 200 '):
                raise RuntimeError('TrueNAS UI did not return HTTP 200')


def renew(client, host, mode, policy):
    if not re.fullmatch(r'[a-z0-9-]+\.[a-z0-9-]+\.ts\.net', host):
        raise ValueError('Expected the NAS Tailscale DNS name')
    config = client.call('system.general.config')
    old = config['ui_certificate']
    if old['common'] != host or old['acme']:
        raise RuntimeError('UI no longer uses the expected imported certificate')
    current = x509.load_pem_x509_certificate(old['certificate'].encode())
    expiry = current.not_valid_after_utc
    due = expiry <= datetime.now(timezone.utc) + timedelta(days=30)
    status = asyncio.run(asyncio.wait_for(tailscale(client, 'status --self --peers=false'), 20))
    if not re.search(rb'^100\.\S+\s+' + re.escape(host.split('.')[0].encode()) + rb'\s', status, re.M):
        raise RuntimeError('Check the NAS Tailscale login and hostname')
    if not due and policy != 'force':
        verify_ui(host, config['ui_httpsport'], current)
        print(f'Valid until {expiry}; renewal not due')
        return
    if mode == 'check':
        print(f'Would renew {host}; current expiry {expiry}')
        return
    if mode != 'apply' or client.call('system.general.checkin_waiting') is not None:
        raise RuntimeError('Cannot renew with pending GUI changes or invalid mode')

    command = f'cert --min-validity=744h --cert-file=- --key-file=- {host}'
    output = asyncio.run(asyncio.wait_for(tailscale(client, command), 180))
    chain = b''.join(re.findall(rb'-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----\n', output, re.S))
    key = re.search(rb'-----BEGIN (?:EC |RSA )?PRIVATE KEY-----.*?-----END (?:EC |RSA )?PRIVATE KEY-----', output, re.S)
    if not chain or not key:
        raise RuntimeError('Tailscale returned no certificate pair; check app logs')
    cert = x509.load_pem_x509_certificate(chain)
    if cert == current and not due:
        verify_ui(host, config['ui_httpsport'], current)
        print(f'Tailscale returned the current certificate, valid until {expiry}')
        return
    if cert.not_valid_after_utc <= expiry:
        raise RuntimeError('Tailscale did not return a newer certificate')
    if serialization.load_pem_private_key(key[0], None).public_key() != cert.public_key():
        raise RuntimeError('Certificate and private key do not match')
    with tempfile.NamedTemporaryFile() as bundle:
        bundle.write(chain)
        bundle.flush()
        subprocess.run(['openssl', 'verify', '-verify_hostname', host, '-untrusted', bundle.name],
                       input=chain, stdout=subprocess.DEVNULL, check=True)

    # A retry after automatic rollback can reuse the already imported certificate.
    name = f'semaphore-ts-{cert.serial_number:x}'
    matches = client.call('certificate.query', [['name', '=', name]])
    if matches:
        new, = matches
        if x509.load_pem_x509_certificate(new['certificate'].encode()) != cert:
            raise RuntimeError('Certificate name collision')
    else:
        new = client.call('certificate.create', dict(create_type='CERTIFICATE_CREATE_IMPORTED',
                          name=name, certificate=chain.decode(), privatekey=key[0].decode() + '\n'), job=True)
    if (client.call('system.general.config')['ui_certificate']['id'] != old['id']
            or client.call('system.general.checkin_waiting') is not None):
        raise RuntimeError('UI configuration changed during renewal')
    client.call('system.general.update', dict(ui_certificate=new['id'], ui_restart_delay=2, rollback_timeout=120))
    # TrueNAS automatically restores the prior UI configuration unless we check in.
    deadline = time.monotonic() + 75
    while True:
        time.sleep(3)
        try:
            verify_ui(host, config['ui_httpsport'], cert)
            break
        except (OSError, RuntimeError):
            if time.monotonic() >= deadline:
                raise
    if client.call('system.general.config')['ui_certificate']['id'] != new['id']:
        raise RuntimeError('UI certificate changed before confirmation')
    client.call('system.general.checkin')
    print(f'Renewed {host} until {cert.not_valid_after_utc}')
    if old['name'] == f'semaphore-ts-{current.serial_number:x}':
        client.call('certificate.delete', old['id'], False, job=True)


if __name__ == '__main__':
    with Client() as api:
        renew(api, *sys.argv[1:])
