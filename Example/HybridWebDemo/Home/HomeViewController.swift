import HybridWebViewKit
import UIKit

/// The demo catalog, grouped by category.
@MainActor
final class HomeViewController: UITableViewController {
    private let context: DemoContext
    private let sections = DemoCatalog.sections
    private var isOpeningDemo = false

    init(context: DemoContext) {
        self.context = context
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "HybridWebViewKit"
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.backButtonDisplayMode = .minimal
        let events = UIBarButtonItem(
            image: UIImage(systemName: "list.bullet.rectangle.portrait"),
            primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                DemoChrome.presentEventLog(for: nil, context: context, from: self)
            }
        )
        events.accessibilityLabel = "Event Log"
        navigationItem.rightBarButtonItem = events
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Demo")
        tableView.tableHeaderView = makeHeader()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let header = tableView.tableHeaderView else { return }
        let size = header.systemLayoutSizeFitting(
            CGSize(width: tableView.bounds.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        if header.frame.height != size.height {
            header.frame.size.height = size.height
            tableView.tableHeaderView = header
        }
    }

    /// Opens a demo, for example from the `-DemoID` launch argument.
    func open(_ demo: Demo, animated: Bool = true) {
        guard !isOpeningDemo else { return }
        isOpeningDemo = true
        Task {
            defer { isOpeningDemo = false }
            do {
                let controller = try await demo.makeViewController(context)
                controller.navigationItem.largeTitleDisplayMode = .never
                navigationController?.pushViewController(controller, animated: animated)
            } catch {
                DemoChrome.showAlert(title: "Cannot Open Demo", message: "\(error)", from: self)
            }
        }
    }

    private func makeHeader() -> UIView {
        let tagline = UILabel()
        tagline.text = "A secure, composable WKWebView container. Every demo below works offline in this app."
        tagline.font = .preferredFont(forTextStyle: .subheadline)
        tagline.textColor = .secondaryLabel

        let version = UILabel()
        version.text = "Version \(HybridWebKitVersion.package) · Bridge protocol \(HybridWebKitVersion.bridgeProtocol)"
        version.font = .preferredFont(forTextStyle: .footnote)
        version.textColor = .tertiaryLabel

        [tagline, version].forEach {
            $0.numberOfLines = 0
            $0.adjustsFontForContentSizeCategory = true
        }

        let stack = UIStackView(arrangedSubviews: [tagline, version])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        let header = UIView()
        header.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: header.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: header.layoutMarginsGuide.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: header.layoutMarginsGuide.trailingAnchor, constant: -4),
        ])
        return header
    }

    // MARK: - Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].demos.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].category.title
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        sections[section].category.footer
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Demo", for: indexPath)
        let demo = sections[indexPath.section].demos[indexPath.row]
        var content = UIListContentConfiguration.subtitleCell()
        content.text = demo.title
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.secondaryText = demo.summary
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.secondaryTextProperties.color = .secondaryLabel
        content.textToSecondaryTextVerticalPadding = 2
        content.image = DemoIcon.image(for: demo)
        content.imageToTextPadding = 14
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityHint = demo.usesNetwork ? "Parts of this demo use the internet." : nil
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        open(sections[indexPath.section].demos[indexPath.row])
    }
}
