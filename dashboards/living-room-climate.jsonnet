local g = import 'github.com/grafana/grafonnet/gen/grafonnet-v13.0.0/main.libsonnet';
local stat = g.panel.stat;
local ts = g.panel.timeSeries;
local prom = g.query.prometheus;

local sensor = 'sensor.living_room_living_rm_temp_sensor_sonoff_snzb_02dr2_';
local metric(name, suffix) = '%s{entity="%s%s"}' % [name, sensor, suffix];
local temperature = metric('hass_sensor_temperature_celsius', 'temperature');
local humidity = metric('hass_sensor_humidity_percent', 'humidity');
local battery = metric('hass_sensor_battery_percent', 'battery');
local steps(pairs) = [{ color: p[0], value: p[1] } for p in pairs];

local statPanel(title, expr, unit, decimals, thresholds, x) =
  stat.new(title)
  + stat.queryOptions.withDatasource('prometheus', '${datasource}')
  + stat.queryOptions.withTargets([
    prom.new('${datasource}', expr) + prom.withRefId('A') + prom.withInstant(),
  ])
  + stat.standardOptions.withUnit(unit)
  + stat.standardOptions.withDecimals(decimals)
  + stat.standardOptions.color.withMode('thresholds')
  + stat.standardOptions.thresholds.withMode('absolute')
  + stat.standardOptions.thresholds.withSteps(steps(thresholds))
  + stat.options.reduceOptions.withCalcs(['lastNotNull'])
  + stat.options.withColorMode('value')
  + stat.options.withGraphMode('none')
  + stat.options.withTextMode('value')
  + stat.gridPos.withH(5) + stat.gridPos.withW(6) + stat.gridPos.withX(x) + stat.gridPos.withY(0);

local history(title, expr, unit, color, h, y) =
  ts.new(title)
  + ts.queryOptions.withDatasource('prometheus', '${datasource}')
  + ts.queryOptions.withTargets([
    prom.new('${datasource}', expr) + prom.withRefId('A') + prom.withLegendFormat(title),
  ])
  + ts.standardOptions.withUnit(unit)
  + ts.standardOptions.color.withMode('fixed')
  + ts.standardOptions.color.withFixedColor(color)
  + ts.fieldConfig.defaults.custom.withLineWidth(2)
  + ts.fieldConfig.defaults.custom.withShowPoints('never')
  + ts.options.legend.withDisplayMode('list')
  + ts.options.legend.withPlacement('bottom')
  + ts.options.tooltip.withMode('single')
  + ts.gridPos.withH(h) + ts.gridPos.withW(24) + ts.gridPos.withX(0) + ts.gridPos.withY(y);

local climateStyle =
  ts.standardOptions.withDecimals(1)
  + ts.fieldConfig.defaults.custom.withFillOpacity(10)
  + ts.fieldConfig.defaults.custom.withGradientMode('opacity')
  + ts.fieldConfig.defaults.custom.withSpanNulls(900000)
  + ts.options.legend.withCalcs(['min', 'mean', 'max']);
local percentRange = ts.standardOptions.withMin(0) + ts.standardOptions.withMax(100);

g.dashboard.new('Living Room Climate')
+ g.dashboard.withUid('living-room-climate')
+ g.dashboard.withDescription('Living Rm Temp Sensor (SONOFF SNZB-02DR2) via Home Assistant')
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
  statPanel('Temperature', temperature, 'celsius', 1, [['blue', null], ['green', 22], ['orange', 28], ['red', 31]], 0),
  statPanel('Humidity', humidity, 'humidity', 1, [['orange', null], ['green', 40], ['orange', 60], ['red', 70]], 6),
  statPanel('Battery', battery, 'percent', 0, [['red', null], ['orange', 20], ['green', 40]], 12) + percentRange,
  statPanel('Last reading', 'time() - ' + metric('hass_last_updated_time_seconds', 'temperature'), 's', 0, [['green', null], ['orange', 1800], ['red', 3600]], 18)
  + stat.panelOptions.withDescription('Time since Home Assistant last received a temperature update from the sensor'),
  history('Temperature', temperature, 'celsius', 'orange', 9, 5) + climateStyle,
  history('Humidity', humidity, 'humidity', 'blue', 9, 14) + climateStyle,
  history('Battery', battery, 'percent', 'green', 7, 23) + percentRange
  + ts.fieldConfig.defaults.custom.withFillOpacity(0)
  + ts.fieldConfig.defaults.custom.withSpanNulls(true),
])
