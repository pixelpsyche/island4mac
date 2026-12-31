import Cocoa
import UniformTypeIdentifiers

/// Global drag detector, modeled on Boring Notch
/// Detects system-wide file drags and fires a callback when a drag enters the notch region
final class DragMonitor {
    
    static let shared = DragMonitor()
    
    // MARK: - Callbacks
    
    typealias VoidCallback = () -> Void
    typealias PositionCallback = (_ globalPoint: CGPoint) -> Void
    typealias DropCallback = (_ urls: [URL]) -> Void
    
    var onDragEntersNotchRegion: VoidCallback?
    var onDragExitsNotchRegion: VoidCallback?
    var onDragMove: PositionCallback?

    /// Fallback drop callback: used when SwiftUI `.onDrop` does not fire in floating panels.
    /// Triggered on global mouse up while dragging content and mouse is inside notchRegion.
    var onDropInNotchRegion: DropCallback?
    
    // MARK: - Private Properties
    
    private var eventMonitor: Any?
    private var resetRegionWorkItem: DispatchWorkItem?
    
    private var pasteboardChangeCount: Int = -1
    private var isDragging: Bool = false
    private var isContentDragging: Bool = false
    private var hasEnteredNotchRegion: Bool = false
    private var didFireDropForCurrentDrag: Bool = false
    
    private var notchRegion: CGRect = .zero
    private let dragPasteboard = NSPasteboard(name: .drag)
    
    // Throttling
    private var lastProcessedTime: TimeInterval = 0
    private let throttleInterval: TimeInterval = 0.05 // 50ms throttle, down from handling every event to 20fps
    
    private init() {}
    
    // MARK: - Public Methods
    
    func updateNotchRegion(_ region: CGRect) {
        self.notchRegion = region
    }
    
    func startMonitoring() {
        stopMonitoring()
        
        // Single global monitor covers mouse down/drag/up to minimize AppKit monitor overhead
        eventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            guard let self else { return }
            switch event.type {
            case .leftMouseDown:
                self.handleMouseDown()
            case .leftMouseDragged:
                self.handleMouseDragged()
            case .leftMouseUp:
                self.handleMouseUp()
            default:
                break
            }
        }
    }
    
    func stopMonitoring() {
        resetRegionWorkItem?.cancel()
        resetRegionWorkItem = nil
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        isDragging = false
        isContentDragging = false
        hasEnteredNotchRegion = false
        didFireDropForCurrentDrag = false
        pasteboardChangeCount = -1
    }

    // MARK: - Event Handlers

    private func handleMouseDown() {
        resetRegionWorkItem?.cancel()
        resetRegionWorkItem = nil
        pasteboardChangeCount = dragPasteboard.changeCount
        isDragging = true
        isContentDragging = false
        hasEnteredNotchRegion = false
        didFireDropForCurrentDrag = false
    }

    private func handleMouseDragged() {
        guard isDragging else { return }

        // Throttle: don't handle every mouseDragged
        let now = Date().timeIntervalSinceReferenceDate
        guard now - lastProcessedTime >= throttleInterval else { return }
        lastProcessedTime = now

        let newContent = dragPasteboard.changeCount != pasteboardChangeCount

        // Check that content is really being dragged (pasteboard changed + content valid)
        if newContent && !isContentDragging && hasValidDragContent() {
            isContentDragging = true
        }

        // Only handle position while content is being dragged
        if isContentDragging {
            let mouseLocation = NSEvent.mouseLocation
            onDragMove?(mouseLocation)

            // Detect entering/leaving the notch region
            let containsMouse = notchRegion.contains(mouseLocation)
            if containsMouse && !hasEnteredNotchRegion {
                hasEnteredNotchRegion = true
                onDragEntersNotchRegion?()
            } else if !containsMouse && hasEnteredNotchRegion {
                hasEnteredNotchRegion = false
                onDragExitsNotchRegion?()
            }
        }
    }

    private func handleMouseUp() {
        guard isDragging else { return }

        let mouseLocation = NSEvent.mouseLocation
        let releasedInsideNotch = notchRegion.contains(mouseLocation)

        if releasedInsideNotch && isContentDragging && !didFireDropForCurrentDrag {
            didFireDropForCurrentDrag = true

            let urls = extractFileURLsFromDragPasteboard()
            if !urls.isEmpty { onDropInNotchRegion?(urls) }
        }

        isDragging = false
        isContentDragging = false
        pasteboardChangeCount = -1

        // Reset the region state after a delay to give the UI time to react
        resetRegionWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.resetRegionWorkItem = nil
            self?.hasEnteredNotchRegion = false
        }
        resetRegionWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
    }
    
    // MARK: - Private Helpers
    
    /// Check whether the drag pasteboard holds valid content
    private func hasValidDragContent() -> Bool {
        autoreleasepool {
            let validTypes: [NSPasteboard.PasteboardType] = [
                .fileURL,
                NSPasteboard.PasteboardType(UTType.url.identifier),
                .string
            ]
            return dragPasteboard.types?.contains(where: validTypes.contains) ?? false
        }
    }

    private func extractFileURLsFromDragPasteboard() -> [URL] {
        autoreleasepool {
            // Prefer NSURL objects (most reliable for Finder drops)
            let options: [NSPasteboard.ReadingOptionKey: Any] = [
                .urlReadingFileURLsOnly: true
            ]

            if let objects = dragPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [NSURL] {
                return objects.compactMap { $0 as URL }
            }

            // Fallback: sometimes file URLs come as plain strings
            if let strings = dragPasteboard.readObjects(forClasses: [NSString.self], options: nil) as? [NSString] {
                return strings
                    .map { $0 as String }
                    .compactMap { URL(string: $0) ?? URL(fileURLWithPath: $0) }
                    .filter { $0.isFileURL }
            }

            return []
        }
    }
    
    deinit {
        resetRegionWorkItem?.cancel()
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
    }
}
