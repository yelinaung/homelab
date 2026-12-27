local g = import 'github.com/grafana/grafonnet/gen/grafonnet-v13.0.0/main.libsonnet';
local table = g.panel.table;
local ts = g.panel.timeSeries;
local prom = g.query.prometheus;

// Every SONOFF SNZB-02DR2 sensor in Home Assistant, labeled with its area's
// display name, so a new sensor shows up without editing this file.
local sensors(suffix) = '.*_sonoff_snzb_02dr2_' + suffix;
local byRoom(expr) =
  'max by (area_name) (%s * on(entity) group_left(area) hass_entity_info'
  % expr + ' * on(area) group_left(area_name) hass_area_info)';
local metric(name, suffix) = '%s{entity=~"%s"}' % [name, sensors(suffix)];
local temperature = metric('hass_sensor_temperature_celsius', 'temperature');
local humidity = metric('hass_sensor_humidity_percent', 'humidity');
local battery = metric('hass_sensor_battery_percent', 'battery');
// Home Assistant stops exporting a sensor's value while it is unavailable, so
// the table shows the last value from the past week instead of nothing.
local latest(expr) = byRoom('last_over_time(%s[7d])' % expr);
local steps(pairs) = [{ color: p[0], value: p[1] } for p in pairs];

local temperatureSteps = steps([['blue', null], ['green', 22], ['orange', 28], ['red', 31]]);
local humiditySteps = steps([['orange', null], ['green', 40], ['orange', 60], ['red', 70]]);
local batterySteps = steps([['red', null], ['orange', 20], ['green', 40]]);
local lastReadingSteps = steps([['green', null], ['orange', 1800], ['red', 3600]]);

local instant(refId, expr) =
  prom.new('${datasource}', expr) + prom.withRefId(refId) + prom.withInstant() + prom.withFormat('table');

local column(name, unit, decimals, thresholdSteps) =
  table.standardOptions.override.byName.new(name)
  + table.standardOptions.override.byName.withPropertiesFromOptions(
    table.standardOptions.withUnit(unit)
    + table.standardOptions.withDecimals(decimals)
    + table.standardOptions.color.withMode('thresholds')
    + table.standardOptions.thresholds.withMode('absolute')
    + table.standardOptions.thresholds.withSteps(thresholdSteps)
    + table.fieldConfig.defaults.custom.withCellOptions({ type: 'color-text' })
  );

local rooms =
  table.new('Rooms')
  + table.panelOptions.withDescription('Latest reading per room. An offline sensor keeps its last value from the past week.')
  + table.queryOptions.withDatasource('prometheus', '${datasource}')
  + table.queryOptions.withTargets([
    instant('A', latest(temperature)),
    instant('B', latest(humidity)),
    instant('C', latest(battery)),
    instant('D', 'time() - ' + byRoom(metric('hass_last_updated_time_seconds', '(temperature|humidity)'))),
    instant('E', 'min by (area_name) (%s * on(entity) group_left(area) hass_entity_info * on(area) group_left(area_name) hass_area_info)'
                 % metric('hass_entity_available', 'temperature')),
  ])
  + table.queryOptions.withTransformations([
    { id: 'merge', options: {} },
    {
      id: 'organize',
      options: {
        excludeByName: { Time: true },
        indexByName: { area_name: 0, 'Value #A': 1, 'Value #B': 2, 'Value #C': 3, 'Value #D': 4, 'Value #E': 5 },
        renameByName: {
          area_name: 'Room',
          'Value #A': 'Temperature',
          'Value #B': 'Humidity',
          'Value #C': 'Battery',
          'Value #D': 'Last reading',
          'Value #E': 'Status',
        },
      },
    },
  ])
  + table.standardOptions.withOverrides([
    column('Temperature', 'celsius', 1, temperatureSteps),
    column('Humidity', 'humidity', 1, humiditySteps),
    column('Battery', 'percent', 0, batterySteps),
    column('Last reading', 's', 0, lastReadingSteps),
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
  + table.options.withSortBy([{ displayName: 'Room', desc: false }])
  + table.gridPos.withH(5) + table.gridPos.withW(24) + table.gridPos.withX(0) + table.gridPos.withY(0);

local history(title, expr, unit, h, y) =
  ts.new(title)
  + ts.queryOptions.withDatasource('prometheus', '${datasource}')
  + ts.queryOptions.withTargets([
    prom.new('${datasource}', byRoom(expr)) + prom.withRefId('A') + prom.withLegendFormat('{{area_name}}'),
  ])
  + ts.standardOptions.withUnit(unit)
  + ts.standardOptions.color.withMode('palette-classic')
  + ts.fieldConfig.defaults.custom.withLineWidth(2)
  + ts.fieldConfig.defaults.custom.withShowPoints('never')
  + ts.options.legend.withDisplayMode('table')
  + ts.options.legend.withPlacement('bottom')
  + ts.options.tooltip.withMode('multi')
  + ts.gridPos.withH(h) + ts.gridPos.withW(24) + ts.gridPos.withX(0) + ts.gridPos.withY(y);

local climateStyle =
  ts.standardOptions.withDecimals(1)
  + ts.fieldConfig.defaults.custom.withFillOpacity(0)
  + ts.fieldConfig.defaults.custom.withSpanNulls(900000)
  + ts.options.legend.withCalcs(['lastNotNull', 'min', 'mean', 'max']);

g.dashboard.new('Home Climate')
+ g.dashboard.withUid('living-room-climate')
+ g.dashboard.withDescription('Temperature and humidity from every SONOFF SNZB-02DR2 sensor, via Home Assistant')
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
  rooms,
  history('Temperature', temperature, 'celsius', 9, 5) + climateStyle,
  history('Humidity', humidity, 'humidity', 9, 14) + climateStyle,
  history('Battery', battery, 'percent', 7, 23)
  + ts.standardOptions.withMin(0) + ts.standardOptions.withMax(100)
  + ts.fieldConfig.defaults.custom.withSpanNulls(true)
  + ts.options.legend.withDisplayMode('list'),
])
