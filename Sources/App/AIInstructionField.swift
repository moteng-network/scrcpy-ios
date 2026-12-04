import SwiftUI
import UIKit

struct AIInstructionField: UIViewRepresentable {
    @Binding var text: String
    @Binding var editing: Bool
    let placeholder: String
    let enabled: Bool
    let submit: () -> Void

    func makeUIView(context: Context) -> Editor {
        let view = Editor()
        view.font = .systemFont(ofSize: 15)
        view.textColor = .white
        view.tintColor = UIColor(Theme.accent)
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.autocapitalizationType = .sentences
        view.accessibilityIdentifier = "aiTask"
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: Editor, context: Context) {
        context.coordinator.field = self
        view.submit = submit
        view.accessibilityLabel = placeholder
        view.isEditable = enabled
        if view.text != text { view.text = text }
        if !editing && view.isFirstResponder { view.resignFirstResponder() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Editor, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, let font = uiView.font else { return nil }
        let natural = uiView.sizeThatFits(CGSize(width:width,height:.greatestFiniteMagnitude)).height
        return CGSize(width:width,height:min(ceil(font.lineHeight*4)+20,max(ceil(font.lineHeight)+20,natural)))
    }

    func makeCoordinator() -> Coordinator { Coordinator(field:self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var field: AIInstructionField
        init(field: AIInstructionField) { self.field = field }
        func textViewDidChange(_ textView: UITextView) { field.text = textView.text }
        func textViewDidBeginEditing(_ textView: UITextView) { field.editing = true }
        func textViewDidEndEditing(_ textView: UITextView) { if field.editing { field.editing = false } }
    }

    final class Editor: UITextView {
        var submit: (() -> Void)?

        override var keyCommands: [UIKeyCommand]? {
            guard isEditable, markedTextRange == nil else { return super.keyCommands }
            let command = UIKeyCommand(input:"\r",modifierFlags:[],action:#selector(submitInstruction))
            command.wantsPriorityOverSystemBehavior = true
            return [command] + (super.keyCommands ?? [])
        }

        @objc private func submitInstruction() { if markedTextRange == nil { submit?() } }
    }
}
