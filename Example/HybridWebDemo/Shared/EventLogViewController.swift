import Combine
import HybridWebViewKit
import UIKit

/// Lists diagnostic events, newest first, for one demo or for all of them.
@MainActor
final class EventLogViewController: UITableViewController {
    private let store: DemoEventStore
    private let demo: Demo?
    private var showsAllDemos: Bool
    private var entries: [DemoEventStore.Entry] = []
    private var subscription: AnyCancellable?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    /// - Parameter demo: The demo whose events to show first, or `nil` for all demos.
    init(store: DemoEventStore, demo: Demo?) {
        self.store = store
        self.demo = demo
        showsAllDemos = demo == nil
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        if let demo {
            let scope = UISegmentedControl(items: [demo.title, "All Demos"])
            scope.selectedSegmentIndex = 0
            scope.accessibilityLabel = "Events to show"
            scope.addAction(UIAction { [weak self, weak scope] _ in
                self?.showsAllDemos = scope?.selectedSegmentIndex == 1
                self?.reload()
            }, for: .valueChanged)
            navigationItem.titleView = scope
        } else {
            navigationItem.title = "Event Log"
        }
        let clear = UIBarButtonItem(
            image: UIImage(systemName: "trash"),
            primaryAction: UIAction { [weak self] _ in self?.clear() }
        )
        clear.accessibilityLabel = "Clear Events"
        let share = UIBarButtonItem(
            image: UIImage(systemName: "square.and.arrow.up"),
            primaryAction: UIAction { [weak self] _ in self?.share() }
        )
        share.accessibilityLabel = "Share Events"
        if presentingViewController != nil, navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .done,
                primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
            )
        }
        navigationItem.rightBarButtonItems = [clear, share]
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Event")
        subscription = store.changes.sink { [weak self] in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    private var scopeID: String? {
        showsAllDemos ? nil : demo?.id
    }

    private func reload() {
        entries = store.entries(forDemoID: scopeID).reversed()
        tableView.reloadData()
        tableView.backgroundView = entries.isEmpty ? makeEmptyView() : nil
    }

    private func clear() {
        store.removeAll(forDemoID: scopeID)
    }

    private func share() {
        let lines = entries.reversed().map { entry -> String in
            let text = DemoEventFormatter(event: entry.record.event)
            let time = Self.timeFormatter.string(from: entry.record.timestamp)
            let detail = text.detail.replacingOccurrences(of: "\n", with: " | ")
            return "\(time) [\(entry.demoTitle)] \(text.title)\(detail.isEmpty ? "" : " | \(detail)")"
        }
        let activity = UIActivityViewController(activityItems: [lines.joined(separator: "\n")], applicationActivities: nil)
        activity.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.last
        present(activity, animated: true)
    }

    private func makeEmptyView() -> UIView {
        let label = UILabel()
        label.text = "No Events Yet\n\nUse the demo; page loads, navigation decisions, bridge calls, downloads and other diagnostic events appear here."
        label.font = .preferredFont(forTextStyle: .callout)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        let container = UIView()
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -40),
            label.leadingAnchor.constraint(equalTo: container.layoutMarginsGuide.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: container.layoutMarginsGuide.trailingAnchor, constant: -24),
        ])
        return container
    }

    // MARK: - Table

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        entries.count
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        entries.isEmpty ? nil : "URLs are redacted by the package: no query strings or fragments."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Event", for: indexPath)
        let entry = entries[indexPath.row]
        let text = DemoEventFormatter(event: entry.record.event)
        var content = UIListContentConfiguration.subtitleCell()
        content.text = text.title
        content.textProperties.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        var detail = [text.detail]
        var meta = [Self.timeFormatter.string(from: entry.record.timestamp), entry.record.mode.rawValue]
        if showsAllDemos {
            meta.append(entry.demoTitle)
        }
        detail.append(meta.joined(separator: " · "))
        content.secondaryText = detail.filter { !$0.isEmpty }.joined(separator: "\n")
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.image = UIImage(systemName: text.symbolName)
        content.imageProperties.tintColor = text.color
        cell.contentConfiguration = content
        cell.selectionStyle = .none
        return cell
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: 0)
    }
}
