local g = import 'github.com/grafana/grafonnet/gen/grafonnet-v13.0.0/main.libsonnet';
local table = g.panel.table;
local ts = g.panel.timeSeries;
local prom = g.query.prometheus;

// Every Home Assistant power socket, whether its entity says "powersocket" or
// "power_socket", labeled by its device name ("TrueNAS Powersocket").
local metric(name, suffix) = '%s{entity=~"sensor\\\\..*power_?socket_%s"}' % [name, suffix];
local bySocket(expr) =
  'max by (socket) (label_replace(%s, "socket", "$1", "friendly_name", "(.*) (Power|Current|Voltage|Summation delivered)"))' % expr;
local power = metric('hass_sensor_power_w', 'power');
local current = metric('hass_sensor_current_a', 'current');
local voltage = metric('hass_sensor_voltage_v', 'voltage');
local energy = metric('hass_sensor_energy_kwh', 'summation_delivered');
// The sockets report a 0 W reading for a few seconds every so often while the
// load keeps running. A 3-minute median drops those, and still shows a socket
// that is switched off.
local smooth(expr) = 'median_over_time(%s[3m])' % expr;

local instant(refId, expr) =
  prom.new('${datasource}', expr) + prom.withRefId(refId) + prom.withInstant() + prom.withFormat('table');

local column(name, unit) =
  table.standardOptions.override.byName.new(name)
  + table.standardOptions.override.byName.withPropertiesFromOptions(table.standardOptions.withUnit(unit));

local sockets =
  table.new('Sockets')
  + table.panelOptions.withDescription('Latest reading per socket. Energy is what each socket used over the selected time range.')
  + table.queryOptions.withDatasource('prometheus', '${datasource}')
  + table.queryOptions.withTargets([
    instant('A', bySocket(power)),
    instant('B', bySocket(current)),
    instant('C', bySocket(voltage)),
    instant('D', bySocket('increase(%s[$__range])' % energy)),
    instant('E', 'min by (socket) (label_replace(%s, "socket", "$1", "friendly_name", "(.*) Power"))'
                 % metric('hass_entity_available', 'power')),
  ])
  + table.queryOptions.withTransformations([
    { id: 'merge', options: {} },
    {
      id: 'organize',
      options: {
        excludeByName: { Time: true },
        indexByName: { socket: 0, 'Value #A': 1, 'Value #B': 2, 'Value #C': 3, 'Value #D': 4, 'Value #E': 5 },
        renameByName: {
          socket: 'Socket',
          'Value #A': 'Power',
          'Value #B': 'Current',
          'Value #C': 'Voltage',
          'Value #D': 'Energy (range)',
          'Value #E': 'Status',
        },
      },
    },
  ])
  + table.standardOptions.withOverrides([
    column('Power', 'watt'),
    column('Current', 'amp'),
    column('Voltage', 'volt'),
    column('Energy (range)', 'kwatth'),
    table.standardOptions.override.byName.new('Status')
    + table.standardOptions.override.byName.withPropertiesFromOptions(
      table.standardOptions.withMappings([
        {
          type: 'value',
          options: {
            '1': { text: 'Online', color: 'green', index: 0 },
            '0': { text: 'Offline', color: 'red', index: 1 },
          },
        },
      ])
      + table.fieldConfig.defaults.custom.withCellOptions({ type: 'color-text' })
    ),
  ])
  + table.options.withSortBy([{ displayName: 'Socket', desc: false }])
  + table.gridPos.withH(5) + table.gridPos.withW(24) + table.gridPos.withX(0) + table.gridPos.withY(0);

local chart(title, targets, unit, gridPos) =
  ts.new(title)
  + ts.queryOptions.withDatasource('prometheus', '${datasource}')
  + ts.queryOptions.withTargets(targets)
  + ts.standardOptions.withUnit(unit)
  + ts.standardOptions.color.withMode('palette-classic')
  + ts.fieldConfig.defaults.custom.withLineWidth(2)
  + ts.fieldConfig.defaults.custom.withShowPoints('never')
  + ts.fieldConfig.defaults.custom.withSpanNulls(300000)
  + ts.options.legend.withPlacement('bottom')
  + ts.options.tooltip.withMode('multi')
  + ts.gridPos.withH(gridPos[0]) + ts.gridPos.withW(gridPos[1]) + ts.gridPos.withX(gridPos[2]) + ts.gridPos.withY(gridPos[3]);
local perSocket(expr) = prom.new('${datasource}', bySocket(expr)) + prom.withRefId('A') + prom.withLegendFormat('{{socket}}');

g.dashboard.new('Home Power')
+ g.dashboard.withUid('home-power')
+ g.dashboard.withDescription('Power use from the smart sockets in Home Assistant')
+ g.dashboard.withTags(['home-assistant'])
+ g.dashboard.withEditable(true)
+ g.dashboard.withRefresh('1m')
+ g.dashboard.time.withFrom('now-24h')
+ g.dashboard.withTimezone('browser')
+ g.dashboard.withVariables([
  g.dashboard.variable.datasource.new('datasource', 'prometheus')
  + g.dashboard.variable.datasource.generalOptions.withLabel('Datasource')
  + g.dashboard.variable.datasource.generalOptions.withCurrent('Prometheus', 'f0f11e5b-d22e-4084-9616-278a6a4fa564'),
])
+ g.dashboard.withPanels([
  sockets,
  chart('Power', [
    perSocket(smooth(power)),
    prom.new('${datasource}', 'sum(%s)' % smooth(power)) + prom.withRefId('B') + prom.withLegendFormat('Total'),
  ], 'watt', [9, 24, 0, 5])
  + ts.options.legend.withDisplayMode('table')
  + ts.options.legend.withCalcs(['lastNotNull', 'min', 'mean', 'max'])
  + ts.standardOptions.withOverrides([
    ts.standardOptions.override.byName.new('Total')
    + ts.standardOptions.override.byName.withPropertiesFromOptions(
      ts.standardOptions.color.withMode('fixed')
      + ts.standardOptions.color.withFixedColor('text')
      + ts.fieldConfig.defaults.custom.withLineStyle({ fill: 'dash', dash: [10, 10] })
      + ts.fieldConfig.defaults.custom.withLineWidth(1)
    ),
  ]),
  chart('Energy per hour', [
    perSocket('increase(%s[1h])' % energy) + prom.withInterval('1h'),
  ], 'kwatth', [8, 24, 0, 14])
  + ts.fieldConfig.defaults.custom.withDrawStyle('bars')
  + ts.fieldConfig.defaults.custom.withFillOpacity(80)
  + ts.fieldConfig.defaults.custom.stacking.withMode('normal')
  + ts.options.legend.withDisplayMode('table')
  + ts.options.legend.withCalcs(['sum']),
  chart('Voltage', [perSocket(voltage)], 'volt', [7, 12, 0, 22])
  + ts.options.legend.withDisplayMode('list'),
  chart('Current', [perSocket(smooth(current))], 'amp', [7, 12, 12, 22])
  + ts.options.legend.withDisplayMode('list'),
])
