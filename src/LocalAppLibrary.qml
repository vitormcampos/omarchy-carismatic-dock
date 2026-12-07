import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "AppSearch.js" as AppSearch

// Local catalog backed by the system's XDG .desktop entries. Service plugins
// do not receive the shell's menu-only appLibrary capability.
Item {
  id: root

  signal appsChanged()

  // Qt can keep a stale theme cache after an installation. Direct file URLs
  // let both the drawer and dock load new icons without restarting the shell.
  property var iconIndex: Object.create(null)
  property var pendingIconIndex: Object.create(null)

  // Omarchy's own app icons are linked into the user's icon dir and redrawn
  // in place after each theme or icon-set switch, which then writes
  // icons.revision. The revision rides on their URLs so the dock reloads them
  // instead of showing the cached previous theme, and a rescan picks up links
  // created or removed for the first time (e.g. the "Original" set).
  readonly property string home: Quickshell.env("HOME")
  readonly property string userIconsPath: (Quickshell.env("XDG_DATA_HOME") || home + "/.local/share") + "/icons/"
  property int themeRevision: 0
  property string lastLinksRevision: ""
  property bool iconsRevisionInitialized: false

  function entryName(entry) {
    return AppSearch.entryName(entry)
  }

  function sortedEntries(query) {
    return AppSearch.sortedEntries(DesktopEntries.applications.values || [], query)
  }

  function iconSource(icon) {
    var revision = root.themeRevision
    function indexedUrl(name) {
      var path = root.iconIndex && Object.prototype.hasOwnProperty.call(root.iconIndex, name) ? root.iconIndex[name] : ""
      return path ? Util.fileUrl(path) + (path.indexOf(root.userIconsPath) === 0 ? "?theme=" + revision : "") : ""
    }
    function lookup(name) {
      var value = String(name || "")
      if (value.length === 0) return ""
      if (value.indexOf("file://") === 0 || value.indexOf("image://") === 0) return value
      if (value.charAt(0) === "/") return Util.fileUrl(value)
      // Prefer the context-limited app/device index: the unconstrained themed
      // lookup can resolve a name such as "zoom" to an action icon instead.
      var found = indexedUrl(value)
      if (found) return found
      return Quickshell.iconPath(value, true)
    }
    var candidates = Array.isArray(icon) ? icon : [icon]
    for (var i = 0; i < candidates.length; i++) {
      var resolved = lookup(candidates[i])
      if (resolved.length > 0) return resolved
    }
    return indexedUrl("application-x-executable") || Quickshell.iconPath("application-x-executable", true)
  }

  function refreshIcons() {
    iconIndexDebounce.restart()
  }

  function iconIndexScanCommand() {
    // Use arrays and a non-login shell: support spaces in XDG paths without
    // sourcing profiles that might retrigger the desktop-entry watcher.
    return [
      'bases=("$HOME/.icons" "${XDG_DATA_HOME:-$HOME/.local/share}/icons");',
      'IFS=: read -r -a dataDirs <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}";',
      'for d in "${dataDirs[@]}"; do [[ -n "$d" ]] && bases+=("$d/icons"); done;',
      '{ for base in "${bases[@]}"; do',
      '[[ -d "$base" ]] && find "$base" \\( -path "*/apps/*" -o -path "*/devices/*" \\) \\( -name "*.svg" -o -name "*.png" -o -name "*.xpm" \\) 2>/dev/null;',
      'done;',
      'if [[ -d /usr/share/pixmaps ]]; then find /usr/share/pixmaps -maxdepth 1 \\( -name "*.svg" -o -name "*.png" -o -name "*.xpm" \\) 2>/dev/null; fi;',
      '} | awk \'/\\.svg$/ { print; next } { other[++n] = $0 } END { for (i = 1; i <= n; i++) print other[i] }\''
    ].join(' ')
  }

  function indexIconLine(path) {
    var value = String(path || "")
    if (value.charAt(0) !== "/") return
    var file = value.slice(value.lastIndexOf("/") + 1)
    var dot = file.lastIndexOf(".")
    var name = dot > 0 ? file.slice(0, dot) : file
    if (!name) return
    var previous = root.pendingIconIndex[name]
    if (!Object.prototype.hasOwnProperty.call(root.pendingIconIndex, name)) {
      root.pendingIconIndex[name] = value
      return
    }
    var size = value.match(/^(.*\/)(\d+)x(\d+)(\/(?:apps|devices)\/[^/]+)$/)
    var oldSize = previous.match(/^(.*\/)(\d+)x(\d+)(\/(?:apps|devices)\/[^/]+)$/)
    if (size && oldSize && size[1] === oldSize[1] && size[4] === oldSize[4]
        && Number(size[2]) * Number(size[3]) > Number(oldSize[2]) * Number(oldSize[3]))
      root.pendingIconIndex[name] = value
  }

  Process {
    id: iconIndexScan
    command: ["bash", "-c", root.iconIndexScanCommand()]
    onStarted: root.pendingIconIndex = Object.create(null)
    stdout: SplitParser {
      onRead: function(line) { root.indexIconLine(line) }
    }
    onExited: function(exitCode) {
      // Swap the map so existing Image bindings are reevaluated as well.
      if (exitCode === 0) root.iconIndex = root.pendingIconIndex
    }
  }

  Timer {
    id: iconIndexDebounce
    interval: 750
    onTriggered: {
      // Do not lose a change that arrived while a scan was still running.
      if (iconIndexScan.running) restart()
      else iconIndexScan.running = true
    }
  }

  function launch(desktopId, name) {
    var id = String(desktopId || "")
    if (!id) return
    var entry = DesktopEntries.byId(id)
    if (entry && entry.runInTerminal) {
      var command = (entry.command || []).filter(function(word) {
        return !/^%[a-zA-Z]$/.test(String(word))
      })
      if (command.length > 0) {
        Util.execDetached("omarchy-launch-tui " + command.map(function(word) { return Util.shellQuote(word) }).join(" "))
        return
      }
    }
    Util.execDetached("uwsm-app -- gtk-launch " + Util.shellQuote(id + ".desktop"))
  }

  function quickActions(entry) {
    return Array.from(entry && entry.actions || []).filter(function(action) {
      return action && action.id && action.name && action.command && action.command.length > 0
    })
  }

  function launchAction(entry, action) {
    // UWSM resolves the action through the desktop entry, including its
    // working directory, field codes and terminal preference.
    Quickshell.execDetached(["uwsm-app", "--", entry.id + ".desktop:" + action.id])
  }

  function remove(desktopId, name) {
    var id = String(desktopId || "")
    if (!id) return
    Util.execDetached("omarchy-remove-launcher-entry " + Util.shellQuote(id) + " " + Util.shellQuote(String(name || id)))
  }

  // Open one path with an app that declares a file field code in its Exec line.
  // Field codes are substituted here rather than through gtk-launch, which
  // cannot pass arguments, and the result still runs inside the uwsm scope.
  function launchWithFile(desktopId, path, name) {
    var id = String(desktopId || "")
    var file = String(path || "")
    if (!id || !file) return false
    var entry = DesktopEntries.byId(id)
    if (!entry) return false
    var words = (entry.command || []).map(String)
    var takesFile = words.some(function(word) { return /%[fFuU]/.test(word) })
    if (!takesFile) {
      Util.execDetached("notify-send 'Carismatic Dock' " + Util.shellQuote(String(name || id) + " cannot open files"))
      return false
    }
    var uri = "file://" + file.split("/").map(encodeURIComponent).join("/")
    // Field codes may be standalone tokens or embedded in one, so expand each
    // word in place. Codes this launcher cannot honour (%i, %c, %k, ...) drop
    // out, as do words that become empty.
    function expand(word) {
      var out = ""
      var last = 0
      var re = /%%|%[fFuU]|%[a-zA-Z]/g
      var match
      while ((match = re.exec(word)) !== null) {
        out += word.slice(last, match.index)
        last = match.index + match[0].length
        if (match[0] === "%%") out += "%"
        else if (/^%[fF]$/.test(match[0])) out += file
        else if (/^%[uU]$/.test(match[0])) out += uri
      }
      return out + word.slice(last)
    }
    var args = []
    for (var i = 0; i < words.length; i++) {
      var word = expand(words[i])
      if (word !== "") args.push(word)
    }
    if (args.length === 0) return false
    var quoted = args.map(function(word) { return Util.shellQuote(word) }).join(" ")
    if (entry.runInTerminal) Util.execDetached("omarchy-launch-tui " + quoted)
    else Util.execDetached("uwsm-app -- " + quoted)
    return true
  }

  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() {
      root.refreshIcons()
      root.appsChanged()
    }
  }

  Component.onCompleted: root.refreshIcons()

  // Watch Omarchy's icon-set revision so an Appearance > Icons pick or a
  // theme change redraws the dock without restarting the shell.
  FileView {
    path: root.home + "/.local/state/omarchy/current/icons.revision"
    watchChanges: true
    preload: true
    printErrors: false
    onFileChanged: reload()
    onLoadFailed: root.iconsRevisionInitialized = true
    onLoaded: {
      var parts = String(text() || "").trim().split(/\s+/)
      var linksRev = parts.length >= 2 ? parts[1] : ""
      if (!root.iconsRevisionInitialized) {
        root.iconsRevisionInitialized = true
        root.lastLinksRevision = linksRev
        return
      }
      root.themeRevision++
      // A redraw replaces existing icon files in place; only rescan when the
      // link-change revision advances (e.g. "Original" removes the links) or
      // the index has not been populated yet.
      if (linksRev === "" || linksRev !== root.lastLinksRevision || Object.keys(root.iconIndex).length === 0) {
        root.lastLinksRevision = linksRev
        root.refreshIcons()
      }
    }
  }
}
