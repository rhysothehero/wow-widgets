import SwiftUI

/// Single place that knows every dock widget: its menu label and its view. Widgets are self-contained.
enum DockWidgetCatalog {
  static func label(_ id: String) -> String {
    switch id {
    case "pomodoro": return "Pomodoro"
    case "water": return "Drink water"
    case "todos": return "Todos"
    case "clocks": return "World clocks"
    case "notes": return "Quick notes"
    case "sysstats": return "System stats"
    case "toggles": return "Quick toggles"
    case "audio": return "Audio controls"
    case "screenshots": return "Screenshots"
    case "colorpicker": return "Colour picker"
    case "converter": return "Converter"
    case "apps": return "Apps & folders"
    case "bookmarks": return "Bookmarks"
    case "downloads": return "Files & downloads"
    case "emoji": return "Emoji"
    case "internet": return "Internet speed"
    case "bambu": return "Bambu printer"
    case "disk": return "Drive space"
    default: return id
    }
  }

  @ViewBuilder
  static func view(for id: String) -> some View {
    switch id {
    case "pomodoro": PomodoroDockWidget()
    case "water": WaterDockWidget()
    case "todos": TodosDockWidget()
    case "clocks": ClocksDockWidget()
    case "notes": NotesDockWidget()
    case "sysstats": SystemStatsDockWidget()
    case "toggles": TogglesDockWidget()
    case "audio": AudioDockWidget()
    case "screenshots": ScreenshotsDockWidget()
    case "colorpicker": ColorPickerDockWidget()
    case "converter": ConverterDockWidget()
    case "apps": AppsDockWidget()
    case "bookmarks": BookmarksDockWidget()
    case "downloads": DownloadsDockWidget()
    case "emoji": EmojiDockWidget()
    case "internet": InternetDockWidget()
    case "bambu": BambuDockWidget()
    case "disk": DrivesDockWidget()
    default: EmptyView()
    }
  }
}
