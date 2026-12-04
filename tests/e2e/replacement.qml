import QtQuick
import Quickshell
import qs.Commons
import "host" as Host

ShellRoot {
    id: harness
    property var config: ({})
    property int assertions: 0
    property int writes: 0
    readonly property var manifest: JSON.parse(Quickshell.env("WEATHER_TEST_MANIFEST"))
    readonly property string pluginId: manifest.id
    readonly property string sourceId: "omarchy.weather"

    Host.PluginRegistry {
        id: registry
        // Exercise the real registry logic without starting filesystem scans/watchers.
        function ensureUserDir() {}
        shellConfigProvider: function() { return harness.config }
        shellConfigMutator: function(mutator) {
            var next = JSON.parse(JSON.stringify(harness.config))
            mutator(next)
            harness.config = next
            harness.writes++
        }
    }

    function check(condition, message) {
        if (!condition) throw new Error(message)
        assertions++
    }

    function layout(section, entry) {
        // Every section the host knows (Omarchy 4.5+ adds centerBegin/centerEnd/tray),
        // so registry writes that normalize the layout shape don't read as changes.
        var sections = {}
        Util.barSections.forEach(function(name) { sections[name] = [] })
        var value = {
            bar: { layout: sections },
            plugins: [], disabledPlugins: [], customSetting: { keep: true }
        }
        value.bar.layout[section] = ["omarchy.clock", entry, "omarchy.tray"]
        return value
    }

    function scan(plugin) {
        registry.parseScanOutput("===firstparty::/fixture/builtin===\n" + JSON.stringify({
            schemaVersion: 1, id: sourceId, name: "Weather", version: "1.0.0",
            kinds: ["bar-widget"], entryPoints: { barWidget: "BarWidget.qml" }
        }) + "\n=== EOM ===\n===thirdparty::/fixture/plugin===\n"
            + JSON.stringify(plugin) + "\n=== EOM ===\n")
    }

    function run() {
        scan(manifest)
        check(registry.installedPlugins[pluginId].omarchy.clonedFrom === sourceId, "scan retains replacement relationship")
        var sections = ["left", "center", "right"]
        sections.forEach(function(section) {
            var entries = [sourceId, { id: sourceId, unit: "imperial", refreshMinutes: 7 }]
            entries.forEach(function(entry) {
                config = layout(section, entry)
                var original = JSON.stringify(config)
                var beforeWrites = writes
                scan(manifest)
                check(JSON.stringify(config) === original && writes === beforeWrites, "install/rescan alone does not alter layout")
                check(registry.setEnabled(pluginId, true, {}), "enable succeeds")
                var replacement = config.bar.layout[section][1]
                check(replacement.id === pluginId, "built-in replaced at same index and section")
                check(config.bar.layout[section].length === 3 && !registry.inBar(sourceId), "no second weather icon")
                check(config.customSetting.keep, "unrelated settings retained")
                if (typeof entry === "object")
                    check(replacement.unit === "imperial" && replacement.refreshMinutes === 7, "inline weather settings retained")
                check(registry.resolveEnabledId(sourceId) === pluginId, "built-in shortcut resolves to replacement")
                var enabled = JSON.stringify(config)
                registry.setEnabled(pluginId, true, {})
                check(JSON.stringify(config) === enabled, "repeated enable is idempotent")
                check(registry.setEnabled(pluginId, false, {}), "disable succeeds")
                var restored = config.bar.layout[section][1]
                check(restored.id === sourceId && !registry.inBar(pluginId), "disable restores built-in in place")
                if (typeof entry === "object")
                    check(restored.unit === "imperial" && restored.refreshMinutes === 7, "restored source keeps settings")
                check(registry.resolveEnabledId(sourceId) === sourceId, "shortcut returns to built-in")
            })
        })

        sections.forEach(function(sourceSection) {
            sections.forEach(function(selectedSection) {
                config = layout(sourceSection, { id: sourceId, unit: "metric", refreshMinutes: 12 })
                if (selectedSection !== sourceSection)
                    config.bar.layout[selectedSection] = ["omarchy.workspaces", "omarchy.system-update"]
                var originalCount = 0
                sections.forEach(function(section) { originalCount += config.bar.layout[section].length })
                check(registry.setEnabled(pluginId, true, { section: selectedSection }), "installer section selection succeeds")
                var location = registry.findBarLocation(config, pluginId, "")
                check(location.found && location.section === selectedSection, "replacement uses the selected section")
                var replacement = config.bar.layout[selectedSection][location.index]
                check(replacement.unit === "metric" && replacement.refreshMinutes === 12, "selected placement retains settings")
                var weatherCount = 0
                var totalCount = 0
                sections.forEach(function(section) {
                    config.bar.layout[section].forEach(function(entry) {
                        var id = registry.barEntryId(entry)
                        check(id !== sourceId, "no built-in weather remains in any section")
                        if (id === pluginId) weatherCount++
                        totalCount++
                    })
                })
                check(weatherCount === 1 && totalCount === originalCount, "exactly one weather widget with no unrelated entries removed")
                var selectedLayout = JSON.stringify(config.bar.layout)
                registry.setEnabled(pluginId, true, { section: selectedSection })
                check(JSON.stringify(config.bar.layout) === selectedLayout, "repeated section selection never adds duplicates")
                check(registry.resolveEnabledId(sourceId) === pluginId, "shortcuts follow selected placement")
                registry.setEnabled(sourceId, true, {})
                check(registry.inBar(sourceId) && !registry.inBar(pluginId), "explicit built-in enable switches back")
            })
        })

        config = { bar: { layout: { left: [], center: ["omarchy.clock"], right: [] } }, plugins: [] }
        registry.setEnabled(pluginId, true, {})
        check(config.bar.layout.center.length === 1 && config.bar.layout.centerEnd[0].id === pluginId,
            "absent source uses centerEnd beside the clock")

        config = layout("center", sourceId)
        config.bar.layout.center.push({ id: pluginId, unit: "metric" })
        var old = JSON.parse(JSON.stringify(manifest))
        delete old.omarchy
        scan(old)
        var existing = JSON.stringify(config)
        var previousWrites = writes
        scan(manifest)
        check(JSON.stringify(config) === existing && writes === previousWrites, "upgrade rescan does not migrate existing duplicates")
        var existingLayout = JSON.stringify(config.bar.layout)
        registry.setEnabled(pluginId, true, {})
        check(JSON.stringify(config.bar.layout) === existingLayout, "already-enabled installations are not silently deduplicated")
    }

    Timer {
        interval: 1
        running: true
        onTriggered: {
            try {
                harness.run()
                console.log("REPLACEMENT_PASS " + harness.assertions + " assertions")
            } catch (error) {
                console.error("REPLACEMENT_FAIL " + error)
            }
            Qt.quit()
        }
    }
}
