import SwiftUI
import WidgetKit

@main
struct RecollectWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RecollectLiveActivity()
        QuickCaptureWidget()
    }
}
