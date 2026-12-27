local g = import 'github.com/grafana/grafonnet/gen/grafonnet-v13.0.0/main.libsonnet';
local ts = g.panel.timeSeries;
local table = g.panel.table;

local dsType = 'grafana-clickhouse-datasource';

// Grafonnet has no ClickHouse query builder, so targets are plain objects.
local target(sql, format) = {
  refId: 'A',
  datasource: { type: dsType, uid: '${datasource}' },
  queryType: 'sql',
  editorType: 'sql',
  format: format,
  rawSql: sql,
};

local seriesSql(label, metrics, group, agg='avg', from='otel_metrics_gauge') = |||
  SELECT
    $__timeInterval(TimeUnix) as time,
    %s,
    %s(Value) as value
  FROM %s
  WHERE ServiceName = 'proxmox-ve'
    AND MetricName %s
    AND $__timeFilter(TimeUnix)
  GROUP BY %s, time
  ORDER BY time
||| % [
  label,
  agg,
  from,
  if std.length(metrics) == 1 then "= '%s'" % metrics[0]
  else 'IN (%s)' % std.join(', ', ["'%s'" % m for m in metrics]),
  group,
];

local uptimeSql(attr, alias, metric) = |||
  SELECT
    Attributes['%s'] as %s,
    max(Value) as uptime_seconds
  FROM otel_metrics_gauge
  WHERE ServiceName = 'proxmox-ve'
    AND MetricName = '%s'
    AND $__timeFilter(TimeUnix)
  GROUP BY %s
  ORDER BY %s
||| % [attr, alias, metric, alias, alias];

local grid(panel, h, x, y) =
  panel.gridPos.withH(h) + panel.gridPos.withW(12) + panel.gridPos.withX(x) + panel.gridPos.withY(y);

local series(title, unit, sql, x, y) =
  ts.new(title)
  + ts.queryOptions.withDatasource(dsType, '${datasource}')
  + ts.queryOptions.withTargets([target(std.rstripChars(sql, '\n'), 0)])
  + ts.queryOptions.withTransformations([
    { id: 'prepareTimeSeries', options: { format: 'many' } },
    { id: 'renameByRegex', options: { regex: '^value (.*)$', renamePattern: '$1' } },
  ])
  + ts.standardOptions.withUnit(unit)
  + ts.standardOptions.color.withMode('palette-classic')
  + ts.fieldConfig.defaults.custom.withDrawStyle('line')
  + ts.fieldConfig.defaults.custom.withFillOpacity(10)
  + ts.fieldConfig.defaults.custom.withLineWidth(1)
  + ts.fieldConfig.defaults.custom.withPointSize(1)
  + ts.fieldConfig.defaults.custom.withShowPoints('never')
  + ts.fieldConfig.defaults.custom.withSpanNulls(false)
  + ts.options.legend.withDisplayMode('list')
  + ts.options.legend.withPlacement('bottom')
  + ts.options.tooltip.withMode('multi')
  + ts.options.tooltip.withSort('none')
  + grid(ts, 8, x, y);

local uptime(title, attr, alias, metric, x) =
  table.new(title)
  + table.queryOptions.withDatasource(dsType, '${datasource}')
  + table.queryOptions.withTargets([target(std.rstripChars(uptimeSql(attr, alias, metric), '\n'), 1)])
  + table.standardOptions.withUnit('s')
  + grid(table, 6, x, 24);

g.dashboard.new('Proxmox VE')
+ g.dashboard.withUid('yewcqf7')
+ g.dashboard.withTags(['Proxmox', 'ClickHouse'])
+ g.dashboard.withEditable(true)
+ g.dashboard.withRefresh('1m')
+ g.dashboard.withTimezone('browser')
+ g.dashboard.withVariables([
  g.dashboard.variable.datasource.new('datasource', dsType)
  + g.dashboard.variable.datasource.generalOptions.withLabel('ClickHouse instance')
  // Grafonnet has no refresh helper for datasource variables. 1 = on dashboard load.
  + { refresh: 1 },
])
+ g.dashboard.withPanels([
  series('Node CPU Usage', 'percentunit', seriesSql("Attributes['node'] as node", ['proxmox_node_cpustat_cpu'], 'node'), 0, 0),
  series('Node Memory (Used vs Total)', 'bytes', seriesSql(
    "concat(Attributes['node'], ' - ', if(MetricName = 'proxmox_node_memory_memused', 'used', 'total')) as series",
    ['proxmox_node_memory_memused', 'proxmox_node_memory_memtotal'],
    "Attributes['node'], MetricName"
  ), 12, 0),
  series('Storage Used vs Total', 'bytes', seriesSql(
    "concat(Attributes['node'], '/', Attributes['storage'], ' - ', if(MetricName = 'proxmox_storage_used', 'used', 'total')) as series",
    ['proxmox_storage_used', 'proxmox_storage_total'],
    "Attributes['node'], Attributes['storage'], MetricName"
  ), 0, 8),
  series('Node Network (cumulative bytes)', 'bytes', seriesSql(
    "concat(Attributes['node'], '/', Attributes['device'], ' ', if(MetricName = 'proxmox_node_network_receive_total', 'rx', 'tx')) as series",
    ['proxmox_node_network_receive_total', 'proxmox_node_network_transmit_total'],
    "Attributes['node'], Attributes['device'], MetricName",
    'max',
    'otel_metrics_sum'
  ), 12, 8) + ts.panelOptions.withDescription('Raw cumulative counters, not rate. Slope = throughput.'),
  series('VM CPU Usage', 'percentunit', seriesSql("Attributes['name'] as vm", ['proxmox_vm_cpu'], 'vm'), 0, 16),
  series('VM Memory (Used vs Max)', 'bytes', seriesSql(
    "concat(Attributes['name'], ' - ', if(MetricName = 'proxmox_vm_mem', 'used', 'max')) as series",
    ['proxmox_vm_mem', 'proxmox_vm_maxmem'],
    "Attributes['name'], MetricName"
  ), 12, 16),
  uptime('Node Uptime', 'node', 'node', 'proxmox_node_uptime', 0),
  uptime('VM Uptime', 'name', 'vm', 'proxmox_vm_uptime', 12),
])
