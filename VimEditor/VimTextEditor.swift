import SwiftUI
import AppKit

/// SwiftUI wrapper around `VimTextView`.
struct VimTextEditor: NSViewRepresentable {
    @Binding var text: String
    var vimEnabled: Bool
    let status: EditorStatus
    let controller: EditorController
    let actions: EditorActions

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder

        let textView = VimTextView(frame: .zero)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.delegate = context.coordinator
        textView.string = text
        // Setting the string leaves the cursor at the end; start at the top like Vim.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.status = status
        textView.actions = actions
        controller.textView = textView
        textView.setVimEnabled(vimEnabled)

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? VimTextView else { return }
        // Only push text that changed outside the editor; typing already updates the binding.
        // (For example a file was opened: start at the top with a fresh undo history.)
        if textView.string != text {
            textView.loadText(text)
        }
        textView.status = status
        textView.actions = actions
        textView.setVimEnabled(vimEnabled)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}
