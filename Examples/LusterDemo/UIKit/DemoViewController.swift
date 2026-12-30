import LusterUI
import UIKit
import UniformTypeIdentifiers

/// The demo: the badge above, drawn by `LusterUIView`, and below it a table of
/// rows that open an SVG, set the lines, the metal, the light, the pose, the
/// entrance, the turning and the back's engraving, and save the badge as a
/// GLB. A badge that cannot be made says why in its place, or in a passing
/// note while another is there, and so does a save; the status line is there
/// with `-status`. The SwiftUI app is the same with
/// `LusterView`.
final class DemoViewController: UIViewController {
    private var settings: DemoSettings {
        didSet { apply() }
    }
    /// Made anew for each entrance picked, to come on as in an app.
    private var badgeView: LusterUIView
    private var entrancePicks = 0
    /// The constraints that place the badge view, made again with it.
    private var badgePlacement: [NSLayoutConstraint] = []
    private let spinner = UIActivityIndicatorView(style: .large)
    /// What the badge's place shows when no badge could be made.
    private let failure = FailureView()
    private let table = UITableView(frame: .zero, style: .insetGrouped)
    private let status = UILabel()
    /// The badge on screen, once it is ready: what the GLB row writes out.
    private var badge: LusterBadge?
    /// Whether the view has a badge up: one stays there while another is
    /// struck, and when that fails.
    private var showsBadge = false
    private let monitor = FrameMonitor()
    private var started = Date()

    private let rows = DemoRow.all

    init() {
        let settings = DemoSettings()
        self.settings = settings
        badgeView = LusterUIView(source: settings.source, appearance: settings.appearance)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        spinner.startAnimating()
        failure.isHidden = true
        let placeholder = UIView()
        for each in [spinner, failure] as [UIView] {
            each.translatesAutoresizingMaskIntoConstraints = false
            placeholder.addSubview(each)
            NSLayoutConstraint.activate([
                each.centerXAnchor.constraint(equalTo: placeholder.centerXAnchor),
                each.centerYAnchor.constraint(equalTo: placeholder.centerYAnchor),
                each.widthAnchor.constraint(
                    lessThanOrEqualTo: placeholder.widthAnchor, constant: -64),
            ])
        }
        self.placeholder = placeholder
        prepare(badgeView)

        table.dataSource = self
        table.delegate = self
        table.backgroundColor = .clear
        table.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        table.register(ValueCell.self, forCellReuseIdentifier: "value")
        table.register(MenuCell.self, forCellReuseIdentifier: "menu")
        table.register(SliderCell.self, forCellReuseIdentifier: "slider")

        status.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        status.textColor = .secondaryLabel
        status.lineBreakMode = .byTruncatingMiddle
        status.text = "idle"
        status.accessibilityIdentifier = "status"

        let shown: [UIView] = Feedback.showsStatus ? [table, status] : [table]
        view.addSubview(badgeView)
        for each in shown {
            each.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(each)
        }
        let safe = view.safeAreaLayoutGuide
        place(badgeView)
        NSLayoutConstraint.activate([
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        if Feedback.showsStatus {
            NSLayoutConstraint.activate([
                status.topAnchor.constraint(equalTo: table.bottomAnchor, constant: 4),
                status.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
                status.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
                status.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
            ])
        } else {
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor).isActive = true
        }
        apply()
        monitor.start()
        if Benchmark.requested {
            Task { [weak self] in
                guard let self else { return }
                await Benchmark.run(monitor: monitor) { self.settings.show($0, titled: $1) }
            }
        }
    }

    /// The badge view's placeholder, handed from one view to the next.
    private var placeholder = UIView()

    private func prepare(_ badgeView: LusterUIView) {
        badgeView.onStateChange = { [weak self] in self?.report($0) }
        badgeView.backgroundColor = .systemBackground
        badgeView.placeholderView = placeholder
    }

    /// A square as wide as the window, or as tall as the height leaves room
    /// for a few rows, over the table, which scrolls in what is left.
    private func place(_ badgeView: LusterUIView) {
        let safe = view.safeAreaLayoutGuide
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        let fullWidth = badgeView.widthAnchor.constraint(equalTo: view.widthAnchor)
        fullWidth.priority = .defaultHigh
        badgePlacement = [
            badgeView.topAnchor.constraint(equalTo: safe.topAnchor),
            badgeView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            badgeView.heightAnchor.constraint(equalTo: badgeView.widthAnchor),
            badgeView.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor),
            badgeView.heightAnchor.constraint(lessThanOrEqualTo: safe.heightAnchor, constant: -200),
            fullWidth,
            table.topAnchor.constraint(equalTo: badgeView.bottomAnchor),
        ]
        NSLayoutConstraint.activate(badgePlacement)
    }

    /// Puts a new badge view in the old one's place, which strikes the badge
    /// again and brings it on with the entrance, from its resting pose.
    private func remakeBadgeView() {
        NSLayoutConstraint.deactivate(badgePlacement)
        badgeView.placeholderView = nil
        badgeView.onStateChange = nil
        badgeView.removeFromSuperview()
        badge = nil
        showsBadge = false
        badgeView = LusterUIView(source: settings.source, appearance: settings.appearance)
        prepare(badgeView)
        view.insertSubview(badgeView, at: 0)
        place(badgeView)
    }

    /// Sets the view from the settings, and the rows to show them. Setting
    /// what is already set does nothing.
    private func apply() {
        if isViewLoaded, settings.entrancePicks != entrancePicks {
            entrancePicks = settings.entrancePicks
            remakeBadgeView()
        }
        badgeView.source = settings.source
        badgeView.options = settings.options
        badgeView.badgeAppearance = settings.appearance
        badgeView.restingTilt = settings.restingTilt
        badgeView.restingSpin = settings.restingSpin
        badgeView.autoRotationEnabled = settings.autoRotationSpeed != 0
        badgeView.autoRotationSpeed = settings.autoRotationSpeed
        badgeView.entranceDuration = TimeInterval(settings.entranceDuration)
        badgeView.entrance = settings.entrance
        guard isViewLoaded else { return }
        // Reconfigured, not reloaded: the slider being dragged stays put.
        table.reconfigureRows(at: table.indexPathsForVisibleRows ?? [])
    }

    /// What the view reports: the status line, and the badge to write out.
    private func report(_ state: LusterState) {
        badge = nil
        switch state {
        case .idle: status.text = "idle"
        case .minting:
            spinner.startAnimating()
            failure.isHidden = true
            monitor.reset()
            started = Date()
            status.text = "minting…"
        case .ready(let badge):
            self.badge = badge
            showsBadge = true
            let ms = Date().timeIntervalSince(started) * 1000
            status.text = String(
                format: "ready %@ · %.0f ms · longest frame gap %.0f ms",
                String(badge.designKey.prefix(6)), ms, monitor.longestGap)
        case .failed(let error):
            spinner.stopAnimating()
            failure.show(error)
            if showsBadge { showNote(Feedback.failed(error)) }
            status.text = "failed: \(error)"
        }
        table.reconfigureRows(at: table.indexPathsForVisibleRows ?? [])
    }

    // MARK: The SVG and the GLB

    /// Whether the file being picked is the back's logo, not the badge.
    private var picksBackLogo = false

    private func openSVG(forBackLogo: Bool = false) {
        picksBackLogo = forBackLogo
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.svg], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    /// Asks for the back's text, engraved once it is done.
    private func editBackText() {
        let alert = UIAlertController(
            title: DemoBackText.title, message: DemoBackText.hint, preferredStyle: .alert)
        alert.addTextField { [settings] field in
            field.text = settings.backText
            field.placeholder = DemoBackText.example
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        let done = UIAlertAction(title: "OK", style: .default) { [weak self, weak alert] _ in
            self?.settings.backText = DemoBackText.plain(alert?.textFields?.first?.text ?? "")
        }
        alert.addAction(done)
        alert.preferredAction = done
        present(alert, animated: true)
    }

    /// Writes the badge out, then asks where to save it.
    private func export() {
        guard let badge else { return }
        let name = settings.exportName
        Task {
            let data = await settings.glb(of: badge)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(name).appendingPathExtension("glb")
            do {
                try data.write(to: url)
            } catch {
                status.text = "failed: \(error.localizedDescription)"
                showNote(Feedback.notSaved(error))
                return
            }
            exporting = (url, data)
            status.text = DemoSettings.saving(as: name)
            let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
            picker.delegate = self
            present(picker, animated: true)
            // Swiping the sheet away tells the picker's delegate nothing.
            picker.presentationController?.delegate = self
        }
    }

    /// The GLB the save sheet is up for, and its bytes.
    private var exporting: (url: URL, data: Data)?

    private func exportEnded(saved: Bool) {
        guard let exporting else { return }
        self.exporting = nil
        try? FileManager.default.removeItem(at: exporting.url)
        let name = exporting.url.deletingPathExtension().lastPathComponent
        status.text =
            saved ? DemoSettings.exported(exporting.data, as: name) : DemoSettings.notSaved
        showNote(saved ? Feedback.saved(exporting.data, as: name) : Feedback.notSaved)
    }

    /// The note that is showing, if one is.
    private weak var note: UIView?

    /// Shows `text` near the bottom for a moment, over what is there.
    private func showNote(_ text: String) {
        note?.removeFromSuperview()
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.numberOfLines = 0
        label.textAlignment = .center
        let capsule = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        capsule.layer.cornerCurve = .continuous
        capsule.clipsToBounds = true
        label.accessibilityIdentifier = "note"
        for each in [label, capsule] as [UIView] {
            each.translatesAutoresizingMaskIntoConstraints = false
        }
        capsule.contentView.addSubview(label)
        view.addSubview(capsule)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: capsule.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: capsule.bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -16),
            capsule.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            capsule.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            capsule.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
        view.layoutIfNeeded()
        capsule.layer.cornerRadius = capsule.bounds.height / 2
        note = capsule
        capsule.alpha = 0
        UIView.animate(withDuration: 0.25) { capsule.alpha = 1 }
        // Not an animation with a delay: that sets the alpha to 0 at once,
        // and VoiceOver would not find the note while it shows.
        Task { [weak capsule] in
            try? await Task.sleep(for: .seconds(2.5))
            UIView.animate(withDuration: 0.25) {
                capsule?.alpha = 0
            } completion: { _ in
                capsule?.removeFromSuperview()
            }
        }
    }
}

extension DemoViewController: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    func documentPicker(
        _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
    ) {
        if exporting != nil {
            exportEnded(saved: true)
        } else if let url = urls.first {
            if picksBackLogo { settings.openBackLogo(url) } else { settings.open(url) }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        exportEnded(saved: false)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        exportEnded(saved: false)
    }
}

extension DemoViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch rows[indexPath.row] {
        case .open:
            let cell = tableView.dequeueReusableCell(withIdentifier: "value", for: indexPath)
            (cell as? ValueCell)?.show(
                DemoMenu.openSymbol, DemoMenu.openTitle, settings.sourceTitle)
            return cell
        case .menu(let menu):
            let cell = tableView.dequeueReusableCell(withIdentifier: "menu", for: indexPath)
            (cell as? MenuCell)?.show(menu, settings: settings) { [weak self] item in
                guard let self else { return }
                if item.opensFile { openSVG(forBackLogo: true) } else { item.apply(&settings) }
            }
            return cell
        case .slider(let slider):
            let cell = tableView.dequeueReusableCell(withIdentifier: "slider", for: indexPath)
            (cell as? SliderCell)?.show(slider, settings: settings) { [weak self] in
                self?.settings[keyPath: slider.value] = $0
            }
            return cell
        case .backText:
            let cell = tableView.dequeueReusableCell(withIdentifier: "value", for: indexPath)
            (cell as? ValueCell)?.show(
                DemoBackText.symbol, DemoBackText.title, DemoBackText.current(settings))
            return cell
        case .export:
            let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
            var content = UIListContentConfiguration.cell()
            content.image = UIImage(systemName: DemoMenu.exportSymbol)
            content.text = DemoMenu.exportTitle
            // Until a badge is ready there is nothing to write.
            let enabled = badge != nil && exporting == nil
            content.textProperties.color = enabled ? .label : .tertiaryLabel
            cell.contentConfiguration = content
            cell.accessoryType = .none
            cell.isUserInteractionEnabled = enabled
            cell.accessibilityIdentifier = DemoMenu.exportTitle
            cell.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
            return cell
        }
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        switch rows[indexPath.row] {
        case .open, .backText, .export: true
        case .menu, .slider: false
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch rows[indexPath.row] {
        case .open: openSVG()
        case .backText: editBackText()
        case .export: export()
        case .menu, .slider: break
        }
    }
}

/// Where the badge would be, when none could be made: what went wrong.
private final class FailureView: UIStackView {
    private let detail = UILabel()

    init() {
        super.init(frame: .zero)
        axis = .vertical
        alignment = .center
        spacing = 8
        let icon = UIImageView(
            image: UIImage(
                systemName: "exclamationmark.triangle",
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .largeTitle)))
        icon.tintColor = .secondaryLabel
        let title = UILabel()
        title.text = Feedback.failureTitle
        title.font = .preferredFont(forTextStyle: .headline)
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        detail.textAlignment = .center
        for each in [icon, title, detail] { addArrangedSubview(each) }
        isAccessibilityElement = true
        accessibilityIdentifier = "failure"
    }

    required init(coder: NSCoder) { fatalError("made in code") }

    func show(_ error: any Error) {
        detail.text = Feedback.describe(error)
        accessibilityLabel = "\(Feedback.failureTitle). \(detail.text ?? "")"
        isHidden = false
    }
}

/// A row that opens something: its name, and at the end what is set and a
/// chevron. A list's own value cell puts a long value on a line below the name.
private final class ValueCell: UITableViewCell {
    /// Only shows: the tap is the row's.
    private let value = UIButton(configuration: .plain())

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        value.isUserInteractionEnabled = false
        // Read with the row, as its value.
        value.isAccessibilityElement = false
        accessoryView = value
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ symbol: String, _ title: String, _ current: String) {
        var content = UIListContentConfiguration.cell()
        content.image = UIImage(systemName: symbol)
        content.text = title
        contentConfiguration = content
        accessibilityIdentifier = title
        accessibilityLabel = title
        accessibilityValue = current
        value.showValue(current, symbol: "chevron.right", color: .secondaryLabel)
    }
}

extension UIButton {
    /// Shows a row's value with the mark of what a tap does, at the row's end
    /// and no wider than leaves room for the name: a file's name can be long.
    fileprivate func showValue(_ value: String, symbol: String, color: UIColor? = nil) {
        // A whole configuration, so the size below is the new title's.
        var configuration = UIButton.Configuration.plain()
        configuration.title = value
        configuration.titleLineBreakMode = .byTruncatingMiddle
        configuration.baseForegroundColor = color
        configuration.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote))
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 4
        configuration.contentInsets.trailing = 0
        self.configuration = configuration
        frame.size = intrinsicContentSize
        frame.size.width = min(frame.width, 180)
    }
}

/// A menu's row: its name, and a button at the end showing the choice that is
/// set and offering the others.
private final class MenuCell: UITableViewCell {
    private let button = UIButton(configuration: .plain())

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        button.showsMenuAsPrimaryAction = true
        accessoryView = button
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ menu: DemoMenu, settings: DemoSettings, pick: @escaping (DemoMenu.Item) -> Void) {
        var content = UIListContentConfiguration.cell()
        content.image = UIImage(systemName: menu.symbol)
        content.text = menu.title
        contentConfiguration = content
        button.menu = UIMenu(
            title: menu.title,
            children: menu.items.map { item in
                UIAction(title: item.title, state: item.isOn(settings) ? .on : .off) { _ in
                    pick(item)
                }
            })
        button.showValue(menu.current(settings), symbol: "chevron.up.chevron.down")
        button.accessibilityIdentifier = menu.title
    }
}

/// A slider's row: the value, which can be copied into an app, over the
/// slider that sets it.
private final class SliderCell: UITableViewCell {
    private let icon = UIImageView()
    private let title = UILabel()
    private let value = UILabel()
    /// Puts the value back to the one the demo opens on. Always there, under
    /// the icon, so nothing moves when the value comes off it or back.
    private let reset = UIButton(configuration: .plain())
    private let slider = UISlider()
    private var shown: DemoSlider?
    private var change: ((Float) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        value.textColor = .secondaryLabel
        value.font = .monospacedDigitSystemFont(ofSize: UIFont.labelFontSize, weight: .regular)
        value.textAlignment = .right
        slider.addTarget(self, action: #selector(slid), for: .valueChanged)
        reset.configuration?.image = UIImage(
            systemName: "arrow.counterclockwise",
            withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .default)
                .applying(UIImage.SymbolConfiguration(weight: .semibold)))
        reset.configuration?.contentInsets = .zero
        // As wide as the icon above it, whatever its own image asks.
        reset.setContentHuggingPriority(.defaultLow, for: .horizontal)
        reset.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        reset.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)

        let top = UIStackView(arrangedSubviews: [icon, title, value])
        top.spacing = 16
        let bottom = UIStackView(arrangedSubviews: [reset, slider])
        bottom.spacing = 16
        let stack = UIStackView(arrangedSubviews: [top, bottom])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: margins.topAnchor),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            // The ↺ in the icon's column, so the slider lines up with the title.
            reset.widthAnchor.constraint(equalTo: icon.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ slider: DemoSlider, settings: DemoSettings, change: @escaping (Float) -> Void) {
        self.change = change
        if shown?.id != slider.id {
            shown = slider
            icon.image = UIImage(systemName: slider.symbol)
            title.text = slider.title
            self.slider.minimumValue = slider.range.lowerBound
            self.slider.maximumValue = slider.range.upperBound
            self.slider.accessibilityIdentifier = slider.title
            reset.accessibilityLabel = slider.resetTitle
            reset.accessibilityIdentifier = slider.resetTitle
        }
        let current = settings[keyPath: slider.value]
        value.text = slider.describe(current)
        reset.isEnabled = slider.isMoved(current)
        if !self.slider.isTracking { self.slider.value = current }
    }

    /// Snapped to the step, so the value shown is one to copy.
    @objc private func slid() {
        guard let shown else { return }
        change?(shown.snapped(slider.value))
    }

    @objc private func resetTapped() {
        guard let shown else { return }
        slider.setValue(shown.reset, animated: true)
        change?(shown.reset)
    }
}
