import SafariServices
import UIKit

/// The About sheet of a demo: what it shows, what to try, the API it uses, and where to read more.
@MainActor
final class DemoInfoViewController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case steps, apis, links
    }

    private enum Link {
        case source
        case article(DemoArticle)
        case events
    }

    private let demo: Demo
    private weak var context: DemoContext?

    init(demo: Demo, context: DemoContext) {
        self.demo = demo
        self.context = context
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var links: [Link] {
        let articles = [demo.article].compactMap { $0 } + demo.relatedArticles
        return [.source] + articles.map(Link.article) + [.events]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "About This Demo"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        tableView.tableHeaderView = makeHeader()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Size the header to its content at the current width and text size.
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

    private func makeHeader() -> UIView {
        let icon = UIImageView(image: DemoIcon.image(for: demo, size: 56))
        icon.isAccessibilityElement = false

        let category = UILabel()
        category.text = demo.category.title.uppercased()
        category.font = .preferredFont(forTextStyle: .caption1)
        category.textColor = .secondaryLabel

        let title = UILabel()
        title.text = demo.title
        title.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 22, weight: .bold))
        title.accessibilityTraits = .header

        let overview = UILabel()
        overview.text = demo.overview + (demo.usesNetwork ? "\n\nParts of this demo reach the internet; everything else works offline." : "")
        overview.font = .preferredFont(forTextStyle: .body)

        [category, title, overview].forEach {
            $0.adjustsFontForContentSizeCategory = true
            $0.numberOfLines = 0
        }

        let stack = UIStackView(arrangedSubviews: [icon, category, title, overview])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.setCustomSpacing(12, after: icon)
        stack.setCustomSpacing(10, after: title)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let header = UIView()
        header.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: header.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: header.layoutMarginsGuide.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: header.layoutMarginsGuide.trailingAnchor, constant: -4),
        ])
        return header
    }

    // MARK: - Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .steps: demo.steps.count
        case .apis: demo.apis.count
        case .links: links.count
        case nil: 0
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .steps: "Try It"
        case .apis: "API in This Demo"
        case .links: "Code and Documentation"
        case nil: nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard Section(rawValue: section) == .links else { return nil }
        return "Source: Example/HybridWebDemo/\(demo.sourceFile)"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = UIListContentConfiguration.cell()
        cell.accessoryType = .none
        cell.selectionStyle = .none
        switch Section(rawValue: indexPath.section) {
        case .steps:
            content.text = demo.steps[indexPath.row]
            content.image = UIImage(systemName: "\(indexPath.row + 1).circle.fill")
            content.imageProperties.tintColor = demo.tint.color
            cell.accessibilityLabel = "Step \(indexPath.row + 1). \(demo.steps[indexPath.row])"
        case .apis:
            content.text = demo.apis[indexPath.row]
            let monospaced = UIFont.monospacedSystemFont(ofSize: 15, weight: .regular)
            content.textProperties.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: monospaced)
        case .links:
            configureLink(links[indexPath.row], content: &content)
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        case nil:
            break
        }
        cell.contentConfiguration = content
        return cell
    }

    private func configureLink(_ link: Link, content: inout UIListContentConfiguration) {
        content = .subtitleCell()
        content.secondaryTextProperties.color = .secondaryLabel
        switch link {
        case .source:
            content.text = "View Source on GitHub"
            content.secondaryText = (demo.sourceFile as NSString).lastPathComponent
            content.image = UIImage(systemName: "chevron.left.forwardslash.chevron.right")
        case .article(let article):
            content.text = "Read the Guide"
            content.secondaryText = article.title
            content.image = UIImage(systemName: "book")
        case .events:
            content.text = "Show Event Log"
            content.secondaryText = "Diagnostic events of this demo"
            content.image = UIImage(systemName: "list.bullet.rectangle.portrait")
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .links else { return }
        switch links[indexPath.row] {
        case .source:
            present(SFSafariViewController(url: DemoRepository.sourceURL(for: demo)), animated: true)
        case .article(let article):
            present(SFSafariViewController(url: DemoRepository.articleURL(article)), animated: true)
        case .events:
            guard let context else { return }
            navigationController?.pushViewController(EventLogViewController(store: context.events, demo: demo), animated: true)
        }
    }
}
