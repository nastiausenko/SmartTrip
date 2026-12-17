import SwiftUI
import UIKit

private typealias TripMenuClose = (@escaping () -> Void) -> Void

struct TripOptionsMenu: View {
    let tripName: String
    let startDate: Date?
    let endDate: Date?
    let onEdit: () -> Void
    let onDelete: () -> Void
    var showsBackground = false
    var usesHeaderStyle = false

    @State private var isPresented = false
    @State private var showShareSheet = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            if usesHeaderStyle {
                TripHeaderIcon(systemName: "ellipsis")
            } else if showsBackground {
                Image(systemName: "ellipsis")
                    .foregroundStyle(TripStyle.ink)
                    .frame(width: 34)
                    .modifier(TripCardPill(horizontalPadding: 0))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            } else {
            Image(systemName: "ellipsis")
                .font(.system(size: showsBackground ? 16 : 18, weight: showsBackground ? .bold : .semibold))
                .foregroundStyle(showsBackground ? Color.white : TripStyle.ink)
                .frame(width: showsBackground ? 30 : 44, height: showsBackground ? 30 : 44)
                .background {
                    if showsBackground {
                        Circle().fill(.white.opacity(0.2))
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("Trip options"))
        .background {
            TripMenuPopover(isPresented: $isPresented, content: menuContent)
        }
        .sheet(isPresented: $showShareSheet) {
            TripShareSheet(text: shareText)
                .presentationDetents([.medium, .large])
        }
    }

    private func menuContent(close: @escaping TripMenuClose) -> some View {
        VStack(spacing: 0) {
            Button {
                close(onEdit)
            } label: {
                menuRow(L10n.text("Edit Trip"), icon: "pencil")
            }

            Button {
                close { showShareSheet = true }
            } label: {
                menuRow(L10n.text("Share Trip"), icon: "square.and.arrow.up")
            }

            Divider()
                .overlay(TripStyle.secondary.opacity(0.1))
                .padding(.horizontal, 16)

            Button(role: .destructive) {
                close(onDelete)
            } label: {
                menuRow(L10n.text("Delete Trip"), icon: "trash", color: .red)
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 6)
        .frame(width: 218)
    }

    private func menuRow(_ title: String, icon: String, color: Color = TripStyle.ink) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .frame(width: 20)
            Text(title)
                .font(.system(size: 14))
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .contentShape(Rectangle())
    }

    private var shareText: String {
        let dates = TripDateFormatting.range(start: startDate, end: endDate)
        return "\(tripName)\n\(dates)"
    }
}

private struct TripMenuPopover<Content: View>: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let content: (@escaping TripMenuClose) -> Content

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context _: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        if isPresented, coordinator.host == nil, controller.view.window != nil {
            let host = UIHostingController(rootView: content { [weak coordinator] action in
                coordinator?.close(action: action)
            })
            host.modalPresentationStyle = .popover
            host.preferredContentSize = host.sizeThatFits(in: CGSize(width: 218, height: 1000))
            host.view.backgroundColor = .clear
            host.view.layer.cornerRadius = 22
            host.view.clipsToBounds = true

            if let popover = host.popoverPresentationController {
                popover.delegate = coordinator
                popover.permittedArrowDirections = []
                popover.popoverBackgroundViewClass = TripPopoverBackground.self
                popover.sourceView = controller.view

                popover.sourceRect = CGRect(
                    x: controller.view.bounds.midX,
                    y: controller.view.bounds.midY + host.preferredContentSize.height / 2 + 15,
                    width: 0,
                    height: 0,
                )
            }
            coordinator.host = host
            controller.present(host, animated: true)
        } else if !isPresented, let host = coordinator.host {
            coordinator.host = nil
            host.dismiss(animated: true)
        }
    }

    final class Coordinator: NSObject, UIPopoverPresentationControllerDelegate {
        var parent: TripMenuPopover
        var host: UIHostingController<Content>?

        init(_ parent: TripMenuPopover) { self.parent = parent }

        func close(action: @escaping () -> Void) {
            guard let host else {
                return
            }
            self.host = nil
            parent.isPresented = false
            host.dismiss(animated: true, completion: action)
        }

        func adaptivePresentationStyle(for _: UIPresentationController) -> UIModalPresentationStyle {
            .none
        }

        func popoverPresentationControllerDidDismissPopover(_: UIPopoverPresentationController) {
            host = nil
            parent.isPresented = false
        }
    }
}

private final class TripPopoverBackground: UIPopoverBackgroundView {
    override var arrowOffset: CGFloat {
        get { 0 }
        set {}
    }

    override var arrowDirection: UIPopoverArrowDirection {
        get { [] }
        set {}
    }

    override class func arrowBase() -> CGFloat { 0 }
    override class func arrowHeight() -> CGFloat { 0 }
    override class func contentViewInsets() -> UIEdgeInsets { .zero }

    override func layoutSubviews() {
        super.layoutSubviews()
        backgroundColor = .white
        layer.cornerRadius = 22
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.12
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 4)
    }
}

private struct TripShareSheet: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
