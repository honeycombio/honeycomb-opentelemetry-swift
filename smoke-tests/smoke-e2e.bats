#!/usr/bin/env bats

export LC_ALL=C

load test_helpers/utilities

CONTAINER_NAME="ios-test"
SMOKE_TEST_SCOPE="io.honeycomb.smoke-test"

setup_file() {
  echo "# 🚧 preparing test" >&3
}
teardown_file() {
  cp collector/data.json collector/data-results/data-${CONTAINER_NAME}.json
}

@test "SDK can send spans" {
  result=$(span_names_for ${SMOKE_TEST_SCOPE})
  assert_equal "$result" '"test-span"'
}

@test "SDK can emits session.id" {
  name="test-span"
  attr_name="session.id"
  type="string"
  result=$(attribute_for_span_key $SMOKE_TEST_SCOPE $name $attr_name $type | sort)
  assert_not_empty "$result"
}

@test "SDK has default resources" {
  assert_equal "$(resource_attribute_named "telemetry.sdk.language" string)" '"swift"'
  assert_equal "$(resource_attribute_named "service.name" string)" '"ios-test"'
  assert_equal "$(resource_attribute_named "service.version" string)" '"0.0.1"'
  assert_equal "$(resource_attribute_named "device.model.identifier" string)" '"arm64"'

  assert_not_empty "$(resource_attribute_named "device.id" string)"

  assert_equal "$(resource_attribute_named "os.type" string)" '"darwin"'
  assert_equal "$(resource_attribute_named "os.name" string)" '"iOS"'

  os_version="$(resource_attribute_named "os.version" string \
    | grep -E '^"[0-9.]+"$')"
  assert_not_empty "$os_version"

  os_description="$(resource_attribute_named "os.description" string \
    | grep -E '^"iOS Version [0-9.]+ \(Build [0-9A-Za-z]+\)"$')"
  assert_not_empty "$os_description"
}

@test "Spans have network attributes" {
  name="test-span"
  attr_name="network.connection.type"
  type="string"
  result=$(attribute_for_span_key $SMOKE_TEST_SCOPE $name $attr_name $type | sort)
  assert_not_empty "$result"
}

@test "Spans have device semantic convention attributes" {
  name="test-span"

  # device.manufacturer should be hardcoded to "Apple"
  result=$(attribute_for_span_key $SMOKE_TEST_SCOPE $name "device.manufacturer" string)
  assert_equal "$result" '"Apple"'

  # device.model.name should be present
  result=$(attribute_for_span_key $SMOKE_TEST_SCOPE $name "device.model.name" string)
  assert_not_empty "$result"
}

@test "SDK sends correct resource attributes" {
  actual=$(resource_attributes_received | jq ".key" | sort | uniq)
  expected='"app.bundle.executable"
"app.bundle.shortVersionString"
"app.bundle.version"
"app.debug.binaryName"
"app.debug.build_uuid"
"device.id"
"device.model.identifier"
"honeycomb.distro.runtime_version"
"honeycomb.distro.version"
"os.description"
"os.name"
"os.type"
"os.version"
"service.name"
"service.version"
"telemetry.distro.name"
"telemetry.distro.version"
"telemetry.sdk.language"
"telemetry.sdk.name"
"telemetry.sdk.version"'
  assert_lines_match_exactly "$actual" "$expected"

  result=$(resource_attribute_named "telemetry.sdk.language" "string" | uniq)
  assert_equal "$result" '"swift"'

  assert_equal $(resource_attribute_named "service.name" "string" | uniq) '"ios-test"'
  assert_equal $(resource_attribute_named "service.version" "string" | uniq) '"0.0.1"'
}

# A helper just for MetricKit attributes, because there's so many of them.
# Arguments:
#   $1 - attribute key
#   $2 - attribute type
mk_attr() {
  scope="io.honeycomb.metrickit"
  span="MXMetricPayload"
  attribute_for_span_key $scope $span $1 $2
}

@test "MetricKit values are present and units are converted" {
  assert_equal "$(mk_attr "metrickit.includes_multiple_application_versions" bool)" false
  assert_equal "$(mk_attr "metrickit.latest_application_version" string)" '"3.14.159"'
  assert_equal "$(mk_attr "metrickit.cpu.cpu_time" double)" 1
  assert_equal "$(mk_attr "metrickit.cpu.instruction_count" double)" 2
  assert_equal "$(mk_attr "metrickit.gpu.time" double)" 10800  # 3 hours
  assert_equal "$(mk_attr "metrickit.cellular_condition.bars_average" double)" 4
  assert_equal "$(mk_attr "metrickit.app_time.foreground_time" double)" 300          # 5 minutes
  assert_equal "$(mk_attr "metrickit.app_time.background_time" double)" 0.000006     # 6 microseconds
  assert_equal "$(mk_attr "metrickit.app_time.background_audio_time" double)" 0.007  # 7 milliseconds
  assert_equal "$(mk_attr "metrickit.app_time.background_location_time" double)" 480 # 8 minutes
  assert_equal "$(mk_attr "metrickit.location_activity.best_accuracy_time" double)" 9
  assert_equal "$(mk_attr "metrickit.location_activity.best_accuracy_for_nav_time" double)" 10
  assert_equal "$(mk_attr "metrickit.location_activity.accuracy_10m_time" double)"  11
  assert_equal "$(mk_attr "metrickit.location_activity.accuracy_100m_time" double)" 12
  assert_equal "$(mk_attr "metrickit.location_activity.accuracy_1km_time" double)" 13
  assert_equal "$(mk_attr "metrickit.location_activity.accuracy_3km_time" double)" 14
  assert_equal "$(mk_attr "metrickit.network_transfer.wifi_upload" double)" 15                 # 15 B
  assert_equal "$(mk_attr "metrickit.network_transfer.wifi_download" double)" 16000            # 16 KB
  assert_equal "$(mk_attr "metrickit.network_transfer.cellular_upload" double)" 17000000       # 17 MB
  assert_equal "$(mk_attr "metrickit.network_transfer.cellular_download" double)" 18000000000  # 18 GB
  assert_equal "$(mk_attr "metrickit.app_launch.time_to_first_draw_average" double)" 1140            # 19 minutes
  assert_equal "$(mk_attr "metrickit.app_launch.app_resume_time_average" double)" 1200               # 20 minutes
  assert_equal "$(mk_attr "metrickit.app_launch.optimized_time_to_first_draw_average" double)" 1260  # 21 minutes
  assert_equal "$(mk_attr "metrickit.app_launch.extended_launch_average" double)" 1320               # 22 minutes
  assert_equal "$(mk_attr "metrickit.app_responsiveness.hang_time_average" double)" 82800  # 23 hours
  assert_equal "$(mk_attr "metrickit.diskio.logical_write_count" double)" 24000000000000  # 24 TB
  assert_equal "$(mk_attr "metrickit.memory.peak_memory_usage" double)" 25
  assert_equal "$(mk_attr "metrickit.memory.suspended_memory_average" double)" 26
  assert_equal "$(mk_attr "metrickit.display.pixel_luminance_average" double)" 27
  assert_equal "$(mk_attr "metrickit.animation.scroll_hitch_time_ratio" double)" 28
  assert_equal "$(mk_attr "metrickit.metadata.pid" int)" '"29"'
  assert_equal "$(mk_attr "metrickit.metadata.app_build_version" string)" '"build"'
  assert_equal "$(mk_attr "metrickit.metadata.device_type" string)" '"device"'
  assert_equal "$(mk_attr "metrickit.metadata.is_test_flight_app" bool)" true
  assert_equal "$(mk_attr "metrickit.metadata.low_power_mode_enabled" bool)" true
  assert_equal "$(mk_attr "metrickit.metadata.os_version" string)" '"os"'
  assert_equal "$(mk_attr "metrickit.metadata.platform_arch" string)" '"arch"'
  assert_equal "$(mk_attr "metrickit.metadata.region_format" string)" '"format"'
  assert_equal "$(mk_attr "metrickit.app_exit.foreground.normal_app_exit_count" int)" '"30"'
  assert_equal "$(mk_attr "metrickit.app_exit.foreground.memory_resource_limit_exit-count" int)" '"31"'
  assert_equal "$(mk_attr "metrickit.app_exit.foreground.bad_access_exit_count" int)" '"32"'
  assert_equal "$(mk_attr "metrickit.app_exit.foreground.abnormal_exit_count" int)" '"33"'
  assert_equal "$(mk_attr "metrickit.app_exit.foreground.illegal_instruction_exit_count" int)" '"34"'
  assert_equal "$(mk_attr "metrickit.app_exit.foreground.app_watchdog_exit_count" int)" '"35"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.normal_app_exit_count" int)" '"36"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.memory_resource_limit_exit_count" int)" '"37"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.cpu_resource_limit_exit_count" int)" '"38"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.memory_pressure_exit_count" int)" '"39"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.bad_access-exit_count" int)" '"40"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.abnormal_exit_count" int)" '"41"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.illegal_instruction_exit_count" int)" '"42"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.app_watchdog_exit_count" int)" '"43"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.suspended_with_locked_file_exit_count" int)" '"44"'
  assert_equal "$(mk_attr "metrickit.app_exit.background.background_task_assertion_timeout_exit_count" int)" '"45"'
}

@test "MXSignpostMetric data is present" {
  scope="io.honeycomb.metrickit"
  span="MXSignpostMetric"

  actual=$(attributes_from_span_named $scope $span | jq .key | sort | uniq)

  # Required attributes (session.previous_id is optional)
  required='"SampleRate"
"app.metadata"
"device.isBatteryMonitoringEnabled"
"device.isLowPowerModeEnabled"
"device.isMultitaskingSupported"
"device.localizedModel"
"device.manufacturer"
"device.model"
"device.model.name"
"device.name"
"device.orientation"
"device.systemName"
"device.systemVersion"
"device.userInterfaceIdiom"
"network.connection.type"
"screen.name"
"screen.path"
"session.id"
"signpost.category"
"signpost.count"
"signpost.cpu_time"
"signpost.hitch_time_ratio"
"signpost.logical_write_count"
"signpost.memory_average"
"signpost.name"'

  assert_lines_present "$actual" "$required"
}

# A helper just for MetricKit /diagnostic/ attributes, because there's so many of them.
# Arguments:
#   $1 - attribute key
#   $2 - attribute type
mk_diag_attr() {
  scope="io.honeycomb.metrickit"
  attribute_for_log_key $scope $1 $2
}

@test "MetricKit diagnostic values are present and units are converted" {
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.cpu_exception.total_cpu_time" double)" 3180        # 53 minutes
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.cpu_exception.total_sampled_time" double)" 194400  # 54 hours
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.disk_write_exception.total_writes_caused" double)" 55000000  # 55 MB
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.hang.hang_duration" double)" 56
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.hang.exception.stacktrace_json" string)" '"fake json stacktrace"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.mach_exception.type" int)" '"57"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.mach_exception.name" string)" '"Unknown exception type: 57"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.mach_exception.description" string)" '"Unknown exception type: 57"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.code" int)" '"58"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.signal" int)" '"59"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.signal.name" string)" '"Unknown signal: 59"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.signal.description" string)" '"Unknown signal: 59"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.objc.message" string)" '"message: 1 2"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.objc.type" string)" '"ExceptionType"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.termination_reason" string)" '"reason"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.objc.name" string)" '"MyCrash"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.objc.classname" string)" '"MyClass"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.crash.exception.stacktrace_json" string)" '"fake json stacktrace"'
  assert_equal "$(mk_diag_attr "metrickit.diagnostic.app_launch.launch_duration" double)" 60
}

@test "URLSession all requests are present" {
  actual=$(attribute_for_span_key "io.honeycomb.urlsession" GET request-id string | sort)
  expected='"data-async-obj"
"data-async-obj-plainsession"
"data-async-obj-preconfigure"
"data-async-obj-session"
"data-async-obj-shared"
"data-async-obj-task"
"data-async-obj-task-plainsession"
"data-async-obj-task-preconfigure"
"data-async-obj-task-session"
"data-async-obj-task-shared"
"data-async-url"
"data-async-url-plainsession"
"data-async-url-preconfigure"
"data-async-url-session"
"data-async-url-shared"
"data-async-url-task"
"data-async-url-task-plainsession"
"data-async-url-task-preconfigure"
"data-async-url-task-session"
"data-async-url-task-shared"
"data-callback-obj"
"data-callback-obj-plainsession"
"data-callback-obj-preconfigure"
"data-callback-obj-session"
"data-callback-obj-shared"
"data-callback-obj-task"
"data-callback-obj-task-plainsession"
"data-callback-obj-task-preconfigure"
"data-callback-obj-task-session"
"data-callback-obj-task-shared"
"data-callback-url"
"data-callback-url-plainsession"
"data-callback-url-preconfigure"
"data-callback-url-session"
"data-callback-url-shared"
"data-callback-url-task"
"data-callback-url-task-plainsession"
"data-callback-url-task-preconfigure"
"data-callback-url-task-session"
"data-callback-url-task-shared"
"download-async-obj"
"download-async-obj-plainsession"
"download-async-obj-preconfigure"
"download-async-obj-session"
"download-async-obj-shared"
"download-async-obj-task"
"download-async-obj-task-plainsession"
"download-async-obj-task-preconfigure"
"download-async-obj-task-session"
"download-async-obj-task-shared"
"download-async-url"
"download-async-url-plainsession"
"download-async-url-preconfigure"
"download-async-url-session"
"download-async-url-shared"
"download-async-url-task"
"download-async-url-task-plainsession"
"download-async-url-task-preconfigure"
"download-async-url-task-session"
"download-async-url-task-shared"
"download-callback-obj"
"download-callback-obj-plainsession"
"download-callback-obj-preconfigure"
"download-callback-obj-session"
"download-callback-obj-shared"
"download-callback-obj-task"
"download-callback-obj-task-plainsession"
"download-callback-obj-task-preconfigure"
"download-callback-obj-task-session"
"download-callback-obj-task-shared"
"download-callback-url"
"download-callback-url-plainsession"
"download-callback-url-preconfigure"
"download-callback-url-session"
"download-callback-url-shared"
"download-callback-url-task"
"download-callback-url-task-plainsession"
"download-callback-url-task-preconfigure"
"download-callback-url-task-session"
"download-callback-url-task-shared"
"upload-async-obj"
"upload-async-obj-plainsession"
"upload-async-obj-preconfigure"
"upload-async-obj-session"
"upload-async-obj-shared"
"upload-async-obj-task"
"upload-async-obj-task-plainsession"
"upload-async-obj-task-preconfigure"
"upload-async-obj-task-session"
"upload-async-obj-task-shared"
"upload-callback-obj"
"upload-callback-obj-plainsession"
"upload-callback-obj-preconfigure"
"upload-callback-obj-session"
"upload-callback-obj-shared"
"upload-callback-obj-task"
"upload-callback-obj-task-plainsession"
"upload-callback-obj-task-preconfigure"
"upload-callback-obj-task-session"
"upload-callback-obj-task-shared"'
  assert_lines_match_exactly "$actual" "$expected"
}

@test "URLSession attributes are correct" {
  result=$(attribute_for_span_key "io.honeycomb.urlsession" GET http.response.status_code int | uniq -c)
  assert_equal "$result" '  100 "200"'

  result=$(attribute_for_span_key "io.honeycomb.urlsession" GET server.address string | uniq -c)
  assert_equal "$result" '  100 "localhost"'
}

# Spans from the URLSession scope whose url.full contains a string.
# Arguments: $1 - string to look for in url.full
urlsession_spans_with_url_containing() {
  spans_from_scope_named "io.honeycomb.urlsession" \
    | jq -s "[.[] | select(any(.attributes[]?; .key == \"url.full\" and (.value.stringValue | contains(\"$1\"))))]"
}

@test "URLSession request filter leaves out filtered requests" {
  # The app's filter rejects /filtered-api. The request was made, which the UI test checks.
  result=$(urlsession_spans_with_url_containing "/filtered-api" | jq length)
  assert_equal "$result" "0"

  # Requests made at the same time that the filter allows still have spans.
  result=$(urlsession_spans_with_url_containing "/named-api/42" | jq length)
  assert_equal "$result" "1"
  result=$(urlsession_spans_with_url_containing "/error-api" | jq length)
  assert_equal "$result" "1"
}

@test "URLSession span name provider names spans" {
  # The app's provider renames these two paths.
  result=$(urlsession_spans_with_url_containing "/named-api/42" | jq -r ".[].name")
  assert_equal "$result" "GET /named-api/:id"
  result=$(urlsession_spans_with_url_containing "/error-api" | jq -r ".[].name")
  assert_equal "$result" "GET /error-api"

  # It returns nil for everything else, so those keep the HTTP method as their name.
  result=$(urlsession_spans_with_url_containing "/simple-api" | jq -c "[.[].name] | unique")
  assert_equal "$result" '["GET"]'
}

@test "URLSession error responses have error status" {
  span=$(urlsession_spans_with_url_containing "/error-api" | jq ".[0]")

  result=$(echo "$span" | jq -r '.attributes[] | select(.key == "http.response.status_code").value.intValue')
  assert_equal "$result" "500"

  # The collector writes the status code as a number or as its enum name, depending on version.
  result=$(echo "$span" | jq -r '.status.code')
  [[ "$result" == "2" || "$result" == "STATUS_CODE_ERROR" ]] || {
    echo "unexpected status code: $result" >&2
    return 1
  }
  assert_equal "$(echo "$span" | jq -r '.status.message')" "500"
}

@test "URLSession success responses do not have error status" {
  # Status is unset for a 200, which the collector leaves out or writes as 0.
  for path in "/named-api/42" "/simple-api"; do
    result=$(urlsession_spans_with_url_containing "$path" | jq -r '.[].status.code // 0' | sort -u)
    [[ "$result" == "0" || "$result" == "STATUS_CODE_UNSET" ]] || {
      echo "$path has unexpected status code: $result" >&2
      return 1
    }
  done
}

@test "Render Instrumentation attributes are correct" {
  # we got the spans we expect
  actual=$(span_names_for "io.honeycomb.view" | sort | uniq -c)
  expected='   7 "View Body"
   7 "View Render"'
  assert_lines_match_exactly "$actual" "$expected"

  # the View Render spans are tracking the views we expect
  actual_view_names=$(attribute_for_span_key "io.honeycomb.view" "View Render" "view.name" string | sort)
  expected_view_names='"expensive text 1"
"expensive text 2"
"expensive text 3"
"expensive text 4"
"main view"
"nested expensive text"
"nested expensive view"'
  assert_lines_match_exactly "$actual_view_names" "$expected_view_names"
}

@test "UIViewController attributes are correct" {
    result=$(attributes_from_span_named "io.honeycomb.uikit" viewDidAppear \
        | jq "select (.key == \"screen.name\")" \
        | jq "select (.value.stringValue == \"UIKit Menu\").value.stringValue" \
        | uniq)
    assert_equal "$result" '"UIKit Menu"'

    result=$(attributes_from_span_named "io.honeycomb.uikit" viewDidDisappear \
        | jq "select (.key == \"screen.name\")" \
        | jq "select (.value.stringValue == \"UIKit Menu\").value.stringValue" \
        | uniq)
    assert_equal "$result" '"UIKit Menu"'

    result=$(attributes_from_span_named "io.honeycomb.uikit" viewDidAppear \
        | jq "select (.key == \"screen.name\")" \
        | jq "select (.value.stringValue == \"UI KIT SCREEN OVERRIDE\").value.stringValue" \
        | uniq)
    assert_equal "$result" '"UI KIT SCREEN OVERRIDE"'

    result=$(attributes_from_span_named "io.honeycomb.uikit" viewDidDisappear \
        | jq "select (.key == \"screen.name\")" \
        | jq "select (.value.stringValue == \"UI KIT SCREEN OVERRIDE\").value.stringValue" \
        | uniq)
    assert_equal "$result" '"UI KIT SCREEN OVERRIDE"'
}

@test "UITabView attributes are correct" {
    result=$(attributes_from_span_named "io.honeycomb.uikit" viewDidAppear \
        | jq "select (.key == \"view.class\")" \
        | jq "select (.value.stringValue == \"SwiftUI.UIKitTabBarController\").value.stringValue" \
        | uniq)
    assert_equal "$result" '"SwiftUI.UIKitTabBarController"'
}

@test "UIKit touch events are captured" {
    assert_not_empty $(spans_on_view_named "io.honeycomb.uikit" "Touch Began" "Simple Button")
    assert_not_empty $(spans_on_view_named "io.honeycomb.uikit" "Touch Began" "accessibleButton")
    assert_not_empty $(spans_on_view_named "io.honeycomb.uikit" "Touch Began" "switch")

    assert_not_empty $(spans_on_view_named "io.honeycomb.uikit" "Touch Ended" "Simple Button")
    assert_not_empty $(spans_on_view_named "io.honeycomb.uikit" "Touch Ended" "accessibleButton")
    # UISwitch does not support Touch Ended events at this time. Apple sets the view to null.

    screen_name_attr=$(attributes_from_span_named "io.honeycomb.uikit" "Touch Began" \
        | jq "select (.key == \"screen.name\")" \
        | jq "select (.value.stringValue == \"UI KIT SCREEN OVERRIDE\").value.stringValue" \
        | uniq
    )
    assert_equal "$screen_name_attr" '"UI KIT SCREEN OVERRIDE"'

    screen_name_attr=$(attributes_from_span_named "io.honeycomb.uikit" "Touch Began" \
        | jq "select (.key == \"screen.name\")" \
        | jq "select (.value.stringValue == \"UIKit Menu\").value.stringValue" \
        | uniq
    )
    assert_equal "$screen_name_attr" '"UIKit Menu"'

    #
    # SwiftUI hierarchies are subject to change, so only check the UIKit part of the path.
    #

    screen_path_attr=$(attributes_from_span_named "io.honeycomb.uikit" "Touch Began" \
        | jq "select (.key == \"screen.path\").value.stringValue" \
        | grep "UI KIT SCREEN OVERRIDE" \
        | sed -e 's/^".*\(\/UIKitNavigationRoot\/UI KIT SCREEN OVERRIDE\)"$/"\1"/' \
        | uniq
    )
    assert_equal "$screen_path_attr" '"/UIKitNavigationRoot/UI KIT SCREEN OVERRIDE"'

    screen_path_attr=$(attributes_from_span_named "io.honeycomb.uikit" "Touch Began" \
        | jq "select (.key == \"screen.path\").value.stringValue" \
        | grep "UIKit Menu" \
        | sed -e 's/^".*\(\/UIKitNavigationRoot\/UIKit Menu\)"$/"\1"/' \
        | uniq
    )
    assert_equal "$screen_path_attr" '"/UIKitNavigationRoot/UIKit Menu"'
}

@test "UIKit click events are captured" {
    assert_not_empty $(spans_on_view_named "io.honeycomb.uikit" "click" "Simple Button")
    assert_not_empty $(spans_on_view_named "io.honeycomb.uikit" "click" "accessibleButton")
}

@test "UIKit touch events have all attributes" {
    span=$(spans_on_view_named "io.honeycomb.uikit" "click" "accessibleButton")

    name=$(echo "$span" | jq '.attributes[] | select(.key == "view.name").value.stringValue')
    assert_equal "$name" '"accessibleButton"'

    class=$(echo "$span" | jq '.attributes[] | select(.key == "view.class").value.stringValue')
    assert_equal "$class" '"UIButton"'

    label=$(echo "$span" | jq '.attributes[] | select(.key == "view.accessibilityLabel").value.stringValue')
    assert_equal "$label" '"Accessible Button"'

    identifier=$(echo "$span" | jq '.attributes[] | select(.key == "view.accessibilityIdentifier").value.stringValue')
    assert_equal "$identifier" '"accessibleButton"'

    text=$(echo "$span" | jq '.attributes[] | select(.key == "view.titleLabel.text").value.stringValue')
    assert_equal "$text" '"Accessible Button"'
}

@test "Navigation spans are correct" {
    result=$(attribute_for_span_key "io.honeycomb.navigation" "NavigationTo" "screen.name" string | sort | uniq -c)
    root_count=$(echo "$result" | grep "\/")
    stack_root_count=$(echo "$result" | grep "NavigationStackRoot")
    yosemite_count=$(echo "$result" | grep "Yosemite")

    assert_equal "$root_count" '   1 "/"'
    assert_equal "$stack_root_count" '   1 "NavigationStackRoot"'
    assert_equal "$yosemite_count" '   3 "{\"name\":\"Yosemite\"}"'

    actual_split_view_paths=$(attribute_for_span_key "io.honeycomb.navigation" "NavigationTo" "screen.path" string | sort | uniq -c | grep "Split View")
    expected_split_view_paths='   1 "/Split View Parks Root"
   2 "/\"Split View Parks Root\"/{\"name\":\"Yosemite\"}"
   1 "/\"Split View Parks Root\"/{\"name\":\"Yosemite\"}/{\"name\":\"Oak Tree\"}"'
    assert_lines_match_exactly "$actual_split_view_paths" "$expected_split_view_paths"

    actual_navigation_to_attributes=$(attributes_from_span_named "io.honeycomb.navigation" "NavigationTo" | jq .key | sort | uniq)
    required_navigation_to_attributes='"SampleRate"
"app.metadata"
"device.isBatteryMonitoringEnabled"
"device.isLowPowerModeEnabled"
"device.isMultitaskingSupported"
"device.localizedModel"
"device.manufacturer"
"device.model"
"device.model.name"
"device.name"
"device.orientation"
"device.systemName"
"device.systemVersion"
"device.userInterfaceIdiom"
"navigation.trigger"
"network.connection.type"
"screen.name"
"screen.path"
"session.id"'
    assert_lines_present "$actual_navigation_to_attributes" "$required_navigation_to_attributes"

    result=$(attribute_for_span_key "io.honeycomb.navigation" "NavigationFrom" "screen.name" string \
        | sort \
        | uniq -c)
    yosemite_count=$(echo "$result" | grep "Yosemite")
    assert_equal "$yosemite_count" '   3 "{\"name\":\"Yosemite\"}"'

    actual_navigation_from_attributes=$(attributes_from_span_named "io.honeycomb.navigation" "NavigationFrom" | jq .key | sort | uniq)
    required_navigation_from_attributes='"SampleRate"
"app.metadata"
"device.isBatteryMonitoringEnabled"
"device.isLowPowerModeEnabled"
"device.isMultitaskingSupported"
"device.localizedModel"
"device.manufacturer"
"device.model"
"device.model.name"
"device.name"
"device.orientation"
"device.systemName"
"device.systemVersion"
"device.userInterfaceIdiom"
"navigation.trigger"
"network.connection.type"
"screen.active.time"
"screen.name"
"screen.path"
"session.id"'
    assert_lines_present "$actual_navigation_from_attributes" "$required_navigation_from_attributes"

    actual_split_view_paths=$(attribute_for_span_key "io.honeycomb.navigation" "NavigationFrom" "screen.path" string \
      | sort \
      | uniq -c \
      | grep "Split View")
    expected_split_view_paths='   2 "/\"Split View Parks Root\"/{\"name\":\"Yosemite\"}"
   1 "/\"Split View Parks Root\"/{\"name\":\"Yosemite\"}/{\"name\":\"Oak Tree\"}"'
    assert_lines_match_exactly "$actual_split_view_paths" "$expected_split_view_paths"
}

@test "Navigation attributes are correct" {
    # Check that a name set explicitly works.
    # Apple doesn't make specific guarantees about when onAppear is called, and it seems to vary
    # based on OS version, so we need to check the attribute on a span that happens after the
    # screen is rendered.
    result=$(spans_received \
      | jq '.scopeSpans[]?.spans[]?.attributes[]?.value.stringValue' \
      | grep -E '^"View Instrumentation"$' \
      | sort -u)
    assert_equal "$result" '"View Instrumentation"'
}

@test "Span Processor gets added correctly" {
    result=$(attribute_for_span_key "io.honeycomb.uikit" "Touch Began" "app.metadata" string | uniq)
    assert_equal "$result" '"extra metadata"'
}

@test "NSException attributes are correct" {
    stacktrace=$(attribute_for_exception_log_of_type "TestException" "exception.stacktrace" string)
    type=$(attribute_for_exception_log_of_type "TestException" "exception.type" string)
    message=$(attribute_for_exception_log_of_type "TestException" "exception.message" string)
    session_id=$(attribute_for_exception_log_of_type "TestException" "session.id" string)
    severity=$(logs_from_scope_named "io.honeycomb.error" \
        | jq "select(.attributes[].value.stringValue == \"TestException\") | .severityText")

    assert_not_empty "$stacktrace"
    assert_equal "$message" '"Exception Handling reason"'
    assert_equal "$type" '"TestException"'
    assert_equal "$severity" '"FATAL"'
    assert_not_empty "$session_id"
}

@test "NSError attributes are correct" {
    code=$(attribute_for_exception_log_of_type "NSError" "nserror.code" int)
    domain=$(attribute_for_exception_log_of_type "NSError" "nserror.domain" string)
    type=$(attribute_for_exception_log_of_type "NSError" "error.type" string)
    message=$(attribute_for_exception_log_of_type "NSError" "error.message" string)
    session_id=$(attribute_for_exception_log_of_type "NSError" "session.id" string)
    severity=$(logs_from_scope_named "io.honeycomb.error" \
        | jq "select(.attributes[].value.stringValue == \"NSError\") | .severityText")

    assert_equal "$code" '"-1"'
    assert_equal "$domain" '"Test Error"'
    assert_equal "$type" '"NSError"'
    assert_equal "$message" "\"The operation couldn’t be completed. (Test Error error -1.)\""
    assert_equal "$severity" '"ERROR"'
    assert_not_empty "$session_id"
}

@test "Swift Error attributes are correct" {
    type=$(attribute_for_exception_log_of_type "TestError" "error.type" string)
    message=$(attribute_for_exception_log_of_type "TestError" "error.message" string)
    session_id=$(attribute_for_exception_log_of_type "TestError" "session.id" string)
    severity=$(logs_from_scope_named "io.honeycomb.error" \
        | jq "select(.attributes[].value.stringValue == \"TestError\") | .severityText")

    assert_equal "$type" '"TestError"'
    assert_equal "$message" "\"The operation couldn’t be completed. (SmokeTest.TestError error 0.)\""
    assert_equal "$severity" '"ERROR"'
    assert_not_empty "$session_id"
}
