import HybridWebViewKit
import UIKit

extension Demo {
    /// Local document mode: HTML the app owns, sized to its content between native views.
    static let localDocument = Demo(
        id: "local-document",
        category: .basics,
        title: "Local Document",
        summary: "Self-sizing HTML between native views, following dark mode",
        symbolName: "doc.richtext",
        tint: .orange,
        overview: """
        Local document mode shows HTML the app owns, such as release notes or an agreement. \
        HybridWebHTMLDocument renders it with a nonce-based Content Security Policy, page scripts are off, \
        and the web view sizes itself to the document so that it scrolls together with native views.
        """,
        steps: [
            "Switch between light and dark mode: the document follows the app.",
            "Tap Show More: the card grows and the native footer moves with it.",
            "Rotate the device or change the text size: the height is measured again.",
            "Tap the link: links open outside the embedded view.",
        ],
        apis: [
            "HybridWebSessionConfiguration.localDocument(html:options:)",
            "HybridWebHTMLDocument",
            "HybridWebLocalDocumentOptions.linkActivation",
            "HybridWebAppearancePolicy.followsHost(documentAdapter:)",
            "HybridWebDocumentAppearanceAdapting",
            "HybridWebView(layoutMode: .selfSizing(.resizeObserver))",
            "HybridWebView.onContentHeightChange",
        ],
        sourceFile: "Demos/Basics/LocalDocumentDemo.swift",
        article: .sessionModes,
        makeViewController: { context in LocalDocumentDemoViewController(context: context) }
    )
}

/// Release notes rendered by WebKit inside a native screen.
final class LocalDocumentDemoViewController: UIViewController {
    private let context: DemoContext
    private let scrollView = UIScrollView()
    private let htmlView = HybridWebView(layoutMode: .selfSizing(.resizeObserver))
    private let heightLabel = UILabel()
    private var showsMore = false
    private lazy var moreButton = UIButton(configuration: .tinted(), primaryAction: UIAction { [weak self] _ in
        self?.toggleMore()
    })

    init(context: DemoContext) {
        self.context = context
        super.init(nibName: nil, bundle: nil)
        navigationItem.title = "Local Document"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        DemoChrome.install(on: self, demo: .localDocument, context: context)
        layoutViews()
        loadDocument()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent {
            htmlView.session?.close()
        }
    }

    private func layoutViews() {
        let eyebrow = makeLabel("NATIVE VIEWS AROUND HTML", style: .caption1, color: .secondaryLabel)
        let title = makeLabel("Release Notes", style: .title1, color: .label)
        title.font = UIFontMetrics(forTextStyle: .title1).scaledFont(for: .systemFont(ofSize: 28, weight: .bold))
        title.accessibilityTraits = .header
        let subtitle = makeLabel(
            "The card below is a HybridWebView. It reports its content height, so the whole screen scrolls as one.",
            style: .subheadline,
            color: .secondaryLabel
        )

        let card = UIView()
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 12
        card.layer.cornerCurve = .continuous
        htmlView.isTransparent = true
        htmlView.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(htmlView)
        NSLayoutConstraint.activate([
            htmlView.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            htmlView.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            htmlView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            htmlView.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
        ])
        htmlView.onContentHeightChange = { [weak self] height in
            self?.heightLabel.text = "Measured document height: \(Int(height.rounded())) pt"
        }

        heightLabel.text = "Measuring…"
        heightLabel.font = .preferredFont(forTextStyle: .footnote)
        heightLabel.adjustsFontForContentSizeCategory = true
        heightLabel.textColor = .secondaryLabel
        heightLabel.numberOfLines = 0

        var buttonConfiguration = UIButton.Configuration.tinted()
        buttonConfiguration.title = "Show More"
        buttonConfiguration.image = UIImage(systemName: "chevron.down")
        buttonConfiguration.imagePlacement = .trailing
        buttonConfiguration.imagePadding = 6
        buttonConfiguration.buttonSize = .large
        moreButton.configuration = buttonConfiguration

        let stack = UIStackView(arrangedSubviews: [eyebrow, title, subtitle, card, heightLabel, moreButton])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(16, after: subtitle)
        stack.setCustomSpacing(10, after: card)
        stack.setCustomSpacing(20, after: heightLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)
        scrollView.addSubview(stack)
        let content = scrollView.contentLayoutGuide
        let readable = view.readableContentGuide
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: readable.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: readable.trailingAnchor),
        ])
    }

    private func makeLabel(_ text: String, style: UIFont.TextStyle, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }

    private func toggleMore() {
        showsMore.toggle()
        moreButton.configuration?.title = showsMore ? "Show Less" : "Show More"
        moreButton.configuration?.image = UIImage(systemName: showsMore ? "chevron.up" : "chevron.down")
        // Page scripts are off, so the app renders a new document. Assigning a new session closes the old one.
        loadDocument()
    }

    private func loadDocument() {
        let document = HybridWebHTMLDocument(
            title: "Release Notes",
            bodyHTML: Self.bodyHTML + (showsMore ? Self.moreHTML : ""),
            styleSheets: [Self.styleSheet],
            language: "en"
        )
        var options = HybridWebLocalDocumentOptions()
        // Links leave the embedded view instead of replacing the document inside it.
        options.linkActivation = .openExternally
        var configuration = HybridWebSessionConfiguration.localDocument(html: document.render(), options: options)
        configuration.observability = context.eventSink(for: .localDocument)
        configuration.appearance = .followsHost(documentAdapter: ReleaseNotesAppearance())
        do {
            let session = try HybridWebSession(configuration: configuration)
            htmlView.session = session
            session.load()
        } catch {
            heightLabel.text = "Cannot load the document: \(error)"
        }
    }

    private static let styleSheet = """
    :root { color-scheme: light dark; --secondary: rgba(60,60,67,.6); --accent: #007aff; }
    @media (prefers-color-scheme: dark) { :root { --secondary: rgba(235,235,245,.6); --accent: #0a84ff; } }
    body { margin: 0; font: -apple-system-body; line-height: 1.45; background: transparent; }
    h2 { font: -apple-system-headline; margin: 4px 0 2px; }
    .meta { font: -apple-system-footnote; color: var(--secondary); margin: 0 0 12px; }
    ul { padding-left: 1.2em; margin: 8px 0; }
    li { margin: 6px 0; }
    a { color: var(--accent); }
    code { font: 0.85em ui-monospace, monospace; }
    .note { border-radius: 10px; padding: 10px 12px; margin: 14px 0 4px; font: -apple-system-subheadline; }
    :root[data-theme="light"] .note { background: #eaf2ff; color: #0b3d91; }
    :root[data-theme="dark"] .note { background: #13233d; color: #b9d4ff; }
    """

    private static let bodyHTML = """
    <h2>Version 2.4</h2>
    <p class="meta">Rendered by WebKit · scripts off</p>
    <ul>
      <li><strong>Offline reading.</strong> Saved articles open without a connection.</li>
      <li><strong>Faster search.</strong> Results appear as you type.</li>
      <li><strong>Accessibility.</strong> Larger tap targets and better VoiceOver labels.</li>
    </ul>
    <p class="note">This box is colored by an appearance adapter. Its script runs in the package's own content \
    world, so it works although page scripts are off.</p>
    <p>Read the <a href="https://www.swift.org/documentation/">full documentation</a> (opens outside the app).</p>
    """

    private static let moreHTML = """
    <h2>Version 2.3</h2>
    <p class="meta">Earlier release</p>
    <ul>
      <li>Redesigned settings with clearer sections.</li>
      <li>Shared lists sync across devices.</li>
      <li>Fixed a crash when rotating during playback.</li>
    </ul>
    <h2>Version 2.2</h2>
    <ul>
      <li>New widgets for the Home Screen.</li>
      <li>Improved battery use in the background.</li>
    </ul>
    """
}

/// Marks the document with the host's color scheme so that the style sheet can react to it.
private struct ReleaseNotesAppearance: HybridWebDocumentAppearanceAdapting {
    func script(applying colorScheme: HybridWebColorScheme) -> String? {
        "document.documentElement.dataset.theme = '\(colorScheme == .dark ? "dark" : "light")';"
    }
}
