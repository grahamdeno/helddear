import SwiftUI
import UIKit

// Horizon components. One oxblood action per screen; quiet things sit on the stone band color.

/// A flow screen: question at the top, choices below, the one action at the bottom.
struct FlowScreen<Content: View, Footer: View>: View {
    var onClose: (() -> Void)?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            if let onClose {
                HStack {
                    Spacer()
                    CloseButton(action: onClose)
                }
                .padding(.horizontal, Brand.space5 - 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Brand.space5)
                    .padding(.top, onClose == nil ? 24 : 4)
                    .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: Brand.space2) { footer }
                .padding(.horizontal, Brand.space5)
                .padding(.bottom, 12)
        }
        .background(Brand.page.ignoresSafeArea())
    }
}

extension FlowScreen where Footer == EmptyView {
    init(onClose: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.onClose = onClose
        self.content = content()
        self.footer = EmptyView()
    }
}

/// The question at the top of a flow screen, with an optional tag above and a line below.
struct Question: View {
    var tag: String?
    var title: String
    var subtitle: String?
    var style: TypeStyle = .display

    var body: some View {
        VStack(alignment: .leading, spacing: Brand.space2) {
            if let tag { Tag(text: tag) }
            Text(title).textStyle(style).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).textStyle(.callout, color: Brand.inkMuted).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct PrimaryButton: View {
    var title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(TypeStyle.bodyStrong.font)
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(Brand.onAction)
                .background(Brand.action, in: RoundedRectangle(cornerRadius: Brand.radius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

struct SecondaryButton: View {
    var title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(TypeStyle.bodyStrong.font)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 56)
                .padding(.horizontal, 12)
                .foregroundStyle(Brand.ink)
                .overlay {
                    RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).strokeBorder(Brand.raisedLine, lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

struct TextLink: View {
    var title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(TypeStyle.callout.font)
                .foregroundStyle(Brand.action)
                .padding(.vertical, 11).padding(.horizontal, 8)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
            .animation(Motion.animation(.easeOut(duration: 0.2)), value: configuration.isPressed)
    }
}

struct Eyebrow: View {
    var text: String
    var body: some View { Text(text).textStyle(.eyebrow, color: Brand.inkMuted).accessibilityAddTraits(.isHeader) }
}

/// A row that is one button: title, optional caption, plain chevron, hairline below.
struct OptionRow<Leading: View, Trailing: View>: View {
    var title: String
    var caption: String?
    var action: () -> Void
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        Button(action: action) {
            HStack(spacing: Brand.space3) {
                leading
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).textStyle(.bodyStrong).multilineTextAlignment(.leading)
                    if let caption { Text(caption).textStyle(.caption, color: Brand.inkMuted).multilineTextAlignment(.leading) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.vertical, Brand.space4)
            .frame(minHeight: 64)
            .overlay(alignment: .bottom) { Rectangle().fill(Brand.hairline).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

extension OptionRow where Leading == EmptyView, Trailing == ChevronDisc {
    init(title: String, caption: String? = nil, action: @escaping () -> Void) {
        self.init(title: title, caption: caption, action: action, leading: { EmptyView() }, trailing: { ChevronDisc() })
    }
}

struct ChevronDisc: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .regular))
            .foregroundStyle(Brand.inkMuted)
            .frame(width: 24, height: 32)
            .accessibilityHidden(true)
    }
}

struct CheckBadge: View {
    var size: CGFloat = 22
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Brand.onAction)
            .frame(width: size, height: size)
            .background(Brand.action, in: Circle())
            .accessibilityHidden(true)
    }
}

/// One callout line on a card strip, such as "Last year: flowers and a call".
struct ContextLine: View {
    var text: String
    var body: some View {
        Text(text).font(Brand.serif(.inline, italic: true)).foregroundStyle(Brand.inkSoft)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = Brand.space4
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(Brand.raised, in: RoundedRectangle(cornerRadius: Brand.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).strokeBorder(Brand.hairline, lineWidth: 0.5)
            }
    }
}

/// Close for sheets and flows: a round 44 pt button, top right (design system v4, Dec 17, 2026).
struct CloseButton: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 16, weight: .regular))
                .foregroundStyle(Brand.ink)
                .frame(width: 44, height: 44)
                .background(Brand.raised, in: Circle())
                .overlay { Circle().strokeBorder(Brand.hairline, lineWidth: 1) }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Close")
    }
}

/// Where an item stands, as a circle: empty to decide, half on the way, filled with a check when ready. The words
/// always sit beside it, so the circle is never the only signal. The one set of readiness marks, used everywhere
/// (design system v4, Dec 17, 2026): grey ring, oxblood half, oxblood fill.
struct StepCircle: View {
    let progress: PartSteps.Progress
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            switch progress {
            case .notStarted:
                Circle().strokeBorder(Brand.raisedLine, lineWidth: 1.5)
            case .started:
                Circle().strokeBorder(Brand.action, lineWidth: 1.5)
                HalfDisc().fill(Brand.action).padding(1.5)
            case .ready:
                Circle().fill(Brand.action)
                Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Brand.onAction)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The left half of a circle.
private struct HalfDisc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addArc(center: c, radius: min(rect.width, rect.height) / 2, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
        p.closeSubpath()
        return p
    }
}

extension Face {
    init(person: Person, size: CGFloat = 44, fill: Color? = nil) {
        self.init(name: person.name, initials: person.initials,
                  image: ContactsService.shared.thumbnail(contactID: person.contactID) ?? PhotoStore.load(person.photoFiles.last),
                  size: size, fill: fill)
    }
}

/// A placeholder tile for a photo that isn't there, or the photo itself.
struct PhotoTile: View {
    var image: UIImage?
    var label: String
    var height: CGFloat = 150
    var radius: CGFloat = Brand.radiusArt

    var body: some View {
        ZStack {
            if let image {
                FaceFillImage(image: image)
            } else {
                Brand.faceFills[0]
                Text(label).textStyle(.caption, color: Brand.ink.opacity(0.8)).multilineTextAlignment(.center).padding(12)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityLabel(label)
    }
}

/// The one-line input. Voice input is the keyboard's own microphone (Held Dear's dictation button was removed, Graham,
/// Nov 25, 2026).
struct LineField: View {
    var label: String
    @Binding var text: String
    var placeholder: String = ""
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(TypeStyle.caption.font).foregroundStyle(Brand.inkMuted)
            TextField(placeholder, text: $text)
                .font(Brand.serif(.section))
                .foregroundStyle(Brand.ink)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .padding(.horizontal, Brand.space4).padding(.vertical, 8)
                .frame(minHeight: 60)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(focused ? Brand.action : Brand.line).frame(height: 1)
                }
                .onTapGesture { focused = true }
        }
    }
}

/// One readiness mark per part, in order. The marks wrap onto more lines instead of running off the page, however
/// many parts there are (Fable, PR #171). Words elsewhere on the row say the same thing, so VoiceOver skips the marks.
struct ReadinessRow: View {
    let progress: [PartSteps.Progress]
    var size: CGFloat = 16

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(progress.enumerated()), id: \.offset) { _, p in
                StepCircle(progress: p, size: size)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}
