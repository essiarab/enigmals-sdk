import UIKit
import EnigmaLSCore
import EnigmaLSAI
import EnigmaLSShell

/// The transcripts the app's own calls kept on this phone, in the phone's own screen (the owner's
/// decision of 13 December: a page never lists nor reads them). The person reads one, exports it as a
/// file, keeps it past its 30 days, deletes it, or opens it in the app: only then is that one transcript
/// given to the page (`open`). With the kit's vault set, the list holds the transcripts the person kept
/// on their other devices too, and a keep or a deletion here reaches them (on-device-ai.md 22.3).
final class TranscriptsViewController: UITableViewController {
    private let kit: EnigmaLSAIKit
    private let open: ((StoredTranscript) -> Void)?
    private var rows: [StoredTranscript] = []

    init(kit: EnigmaLSAIKit, open: ((StoredTranscript) -> Void)?) {
        self.kit = kit
        self.open = open
        super.init(style: .insetGrouped)
        title = CallStrings.text("ai.transcripts")
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
    }

    required init?(coder: NSCoder) { nil }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The person's other devices' transcripts come from their vault while the list is shown
        kit.onTranscriptsChanged = { [weak self] in self?.reload() }
        reload()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        kit.onTranscriptsChanged = nil
    }

    private func reload() {
        rows = kit.listTranscripts()
        tableView.reloadData()
        if rows.isEmpty {
            let empty = UILabel()
            empty.text = CallStrings.text("ai.transcriptsEmpty")
            empty.textAlignment = .center
            empty.numberOfLines = 0
            empty.textColor = .secondaryLabel
            tableView.backgroundView = empty
        } else {
            tableView.backgroundView = nil
        }
    }

    @objc private func close() { dismiss(animated: true) }

    static func when(_ ms: Double) -> String {
        DateFormatter.localizedString(from: Date(timeIntervalSince1970: ms / 1000), dateStyle: .medium, timeStyle: .short)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let transcript = rows[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = CallStrings.text("ai.transcriptWith", name: transcript.call.peerName)
        cell.detailTextLabel?.text = Self.when(transcript.call.startedAt)
        cell.accessoryType = .disclosureIndicator
        if transcript.pinned { cell.imageView?.image = UIImage(systemName: "pin.fill") }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        navigationController?.pushViewController(TranscriptViewController(kit: kit, id: rows[indexPath.row].id, open: open), animated: true)
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let id = rows[indexPath.row].id
        let delete = UIContextualAction(style: .destructive, title: CallStrings.text("ai.transcriptDelete")) { [weak self] _, _, done in
            self?.kit.removeTranscript(id)
            self?.reload()
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }
}

/// One transcript: its lines (the consent's in the person's words), and what may be done with it.
final class TranscriptViewController: UIViewController {
    private let kit: EnigmaLSAIKit
    private let id: String
    private let open: ((StoredTranscript) -> Void)?
    private let text = UITextView()

    init(kit: EnigmaLSAIKit, id: String, open: ((StoredTranscript) -> Void)?) {
        self.kit = kit
        self.id = id
        self.open = open
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        text.isEditable = false
        text.font = .preferredFont(forTextStyle: .body)
        text.adjustsFontForContentSizeCategory = true
        text.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(text)
        NSLayoutConstraint.activate([
            text.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            text.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            text.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            text.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor)
        ])
        render()
    }

    private func render() {
        // A transcript whose time ended is gone (read() deletes it)
        guard let transcript = kit.transcripts.read(id) else {
            navigationController?.popViewController(animated: true)
            return
        }
        title = CallStrings.text("ai.transcriptWith", name: transcript.call.peerName)
        let me = CallStrings.text("you")
        // French puts a narrow no-break space before its colon
        let colon = CallStrings.language.hasPrefix("fr") ? "\u{202F}:" : ":"
        var out = CallStrings.text("ai.machineMade") + "\n\n"
        for line in transcript.lines {
            let who = line.person == nil ? me : line.name
            if line.lang == AILine.consentLang {
                let event = String(line.text.dropFirst(AILine.consentPrefix.count))
                out += "— \(who)\(colon) \(CallStrings.text("ai.consent.\(event)"))\n"
            } else {
                out += "\(who)\(colon) \(AILine.oneLine(line.text))\n"
            }
        }
        text.text = out
        var items: [UIBarButtonItem] = [
            UIBarButtonItem(title: CallStrings.text("ai.transcriptExport"), style: .plain, target: self, action: #selector(exportFile)),
            UIBarButtonItem(title: CallStrings.text("ai.transcriptKeep"), image: UIImage(systemName: transcript.pinned ? "pin.fill" : "pin"),
                            primaryAction: UIAction { [weak self] _ in self?.togglePin() }, menu: nil),
            UIBarButtonItem(title: CallStrings.text("ai.transcriptDelete"), image: UIImage(systemName: "trash"),
                            primaryAction: UIAction { [weak self] _ in self?.delete() }, menu: nil)
        ]
        if open != nil {
            items.insert(UIBarButtonItem(title: CallStrings.text("ai.transcriptOpen"), style: .done, target: self, action: #selector(openInApp)), at: 0)
        }
        navigationItem.rightBarButtonItems = items
    }

    @objc private func exportFile() {
        guard let transcript = kit.transcripts.read(id) else { return }
        let me = CallStrings.text("you")
        let data = transcript.export(.text) { $0 == nil ? me : transcript.call.peerName }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("transcript-\(id).txt")
        guard (try? data.write(to: file, options: [.atomic, .completeFileProtection])) != nil else { return }
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: file) }
        share.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
        present(share, animated: true)
    }

    @objc private func openInApp() {
        guard let transcript = kit.transcripts.read(id) else { return }
        open?(transcript)
        navigationController?.dismiss(animated: true)
    }

    private func togglePin() {
        guard let transcript = kit.transcripts.read(id) else { return }
        try? kit.pinTranscript(id, !transcript.pinned)
        render()
    }

    private func delete() {
        kit.removeTranscript(id)
        navigationController?.popViewController(animated: true)
    }
}
