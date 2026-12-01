//
// Copyright (c) 2026 Viva Republica, Inc.
//
import AppKit
import Foundation
import NectoMacService
import NectoModel
import WebKit
import Testing

private struct DownloadCheckFailed: Error { let message: String }

/// Stands in for the save panel: records what it was asked and answers with a fixed choice.
@MainActor
private final class SavePanelStub {
    var answer: URL?
    /// While set, the question stays open, as a save panel the user hasn't answered.
    var isHolding = false
    private(set) var suggestedNames: [String] = []

    func choose(_ name: String, _: NSWindow) async -> URL? {
        suggestedNames.append(name)
        while isHolding { try? await Task.sleep(for: .milliseconds(20)) }
        return answer
    }
}

/// A panel on screen: the page in a window, as the app shows it.
@MainActor
private struct ShownPage {
    let page: NectoPluginPage
    let window: NSWindow
    let files: URL

    func file(_ name: String) throws -> URL {
        let directory = files.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: name)
    }

    func close() {
        page.invalidate()
        window.close()
        try? FileManager.default.removeItem(at: files)
    }
}

@Suite("WebView downloads", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct NectoWebViewDownloadTests {
    private static let frame = """
        <body><script>
        const link = document.createElement('a');
        link.href = URL.createObjectURL(new Blob(['from a frame']));
        link.download = 'frame.txt';
        document.body.append(link);
        link.click();
        parent.frameClicked = true;
        </script></body>
        """

    private static func show(_ savePanel: SavePanelStub) async throws -> ShownPage {
        let id = "com.example.download-" + UUID().uuidString.lowercased()
        let manifest = NectoPluginManifest(id: id, name: "Download fixture", description: "Synthetic fixture",
            version: "1.0.0", author: "Example", icon: .init(systemName: "testtube.2"),
            assets: ["index.html", "frame.html"], allowedOrigins: ["self"], operations: [])
        let archive = NectoPanelArchive(files: [
            .init(path: "index.html", data: Data("<html><body><script>window.loaded=true</script></body></html>".utf8)),
            .init(path: "frame.html", data: Data(frame.utf8)),
        ])
        let plugin = NectoInstalledPlugin(manifest: manifest, rootURL: URL(filePath: NSTemporaryDirectory()),
            source: .device(appName: "A", appBundleID: "com.example.a"), archive: archive,
            contentIdentity: archive.contentHash)
        let registry = NectoPluginRegistry()
        if let principal = plugin.principal {
            try await registry.install(manifest: plugin.manifest, sourceIdentity: principal.sourceIdentity)
        }
        let page = NectoPluginPage(plugin: plugin, registry: registry, target: nil, websiteDataStore: .nonPersistent(),
                                   downloadDestination: savePanel.choose)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = page.webView
        let shown = ShownPage(page: page, window: window,
                              files: FileManager.default.temporaryDirectory.appending(path: "necto-downloads-" + UUID().uuidString))
        do { try await NectoWebViewSecurityTests.wait(page, for: "window.loaded === true"); return shown }
        catch { shown.close(); throw error }
    }

    /// Clicks `<a download>` in the panel's main frame.
    private static func click(_ page: NectoPluginPage, href: String, name: String) async throws {
        _ = try await page.webView.evaluateJavaScript("""
            {
                const link = document.createElement('a');
                link.href = \(href);
                link.download = '\(name)';
                document.body.append(link);
                link.click();
            }
            void 0
            """)
    }

    private static func blob(_ text: String) -> String { "URL.createObjectURL(new Blob(['\(text)']))" }

    private static func eventually(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw DownloadCheckFailed(message: "Timed out: \(message)")
    }

    private static func text(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }

    @Test("A panel's blob and data downloads are saved where the user chose")
    func savesWhereChosen() async throws {
        let savePanel = SavePanelStub()
        let shown = try await Self.show(savePanel)
        defer { shown.close() }

        let blobFile = try shown.file("chosen.har")
        savePanel.answer = blobFile
        try await Self.click(shown.page, href: Self.blob("from a blob"), name: "necto.har")
        try await Self.eventually("blob saved") { Self.text(blobFile) == "from a blob" }

        // A file already there was confirmed for replacement by the save panel.
        let dataFile = try shown.file("events.json")
        try Data("old".utf8).write(to: dataFile)
        savePanel.answer = dataFile
        try await Self.click(shown.page, href: "'data:application/json,%7B%7D'", name: "events.json")
        try await Self.eventually("data saved") { Self.text(dataFile) == "{}" }

        #expect(savePanel.suggestedNames == ["necto.har", "events.json"])
    }

    @Test("Cancelling the save panel leaves an existing file and the next download still works")
    func cancellingWritesNothing() async throws {
        let savePanel = SavePanelStub()
        let shown = try await Self.show(savePanel)
        defer { shown.close() }

        savePanel.answer = nil
        try await Self.click(shown.page, href: Self.blob("cancelled"), name: "cancelled.txt")
        try await Self.eventually("save panel asked") { savePanel.suggestedNames.count == 1 }

        let file = try shown.file("next.txt")
        savePanel.answer = file
        try await Self.click(shown.page, href: Self.blob("next"), name: "next.txt")
        try await Self.eventually("next saved") { Self.text(file) == "next" }
        #expect(savePanel.suggestedNames == ["cancelled.txt", "next.txt"])
    }

    @Test("Downloads from a frame, another origin or a plain navigation are refused")
    func refusesOtherSources() async throws {
        let savePanel = SavePanelStub()
        let shown = try await Self.show(savePanel)
        defer { shown.close() }
        let page = shown.page
        let entry = page.webView.url

        _ = try await page.webView.evaluateJavaScript("""
            const frame = document.createElement('iframe');
            frame.src = 'frame.html';
            document.body.append(frame);
            void 0
            """)
        try await NectoWebViewSecurityTests.wait(page, for: "window.frameClicked === true")
        _ = try await page.webView.evaluateJavaScript("location.href = 'data:text/plain,navigated'; void 0")
        try await Self.click(page, href: "'blob:necto-plugin://another-plugin/00000000-0000-0000-0000-000000000000'",
                             name: "other.txt")

        // Decisions are made in order, so once this one reaches the save panel the others have
        // been decided too.
        savePanel.answer = try shown.file("sentinel.txt")
        try await Self.click(page, href: Self.blob("sentinel"), name: "sentinel.txt")
        try await Self.eventually("sentinel asked") { savePanel.suggestedNames.contains("sentinel.txt") }

        #expect(savePanel.suggestedNames == ["sentinel.txt"])
        #expect(page.webView.url == entry)
    }

    @Test("A panel that isn't on screen can't ask")
    func hiddenPanelIsRefused() async throws {
        let savePanel = SavePanelStub()
        let shown = try await Self.show(savePanel)
        defer { shown.close() }

        shown.page.webView.isHidden = true
        try await Self.click(shown.page, href: Self.blob("hidden"), name: "hidden.txt")
        // Nothing to wait for when the answer is no: give the decision time to arrive.
        try await Task.sleep(for: .seconds(1))
        #expect(savePanel.suggestedNames.isEmpty)

        shown.page.webView.isHidden = false
        let file = try shown.file("shown.txt")
        savePanel.answer = file
        try await Self.click(shown.page, href: Self.blob("shown"), name: "shown.txt")
        try await Self.eventually("shown saved") { Self.text(file) == "shown" }
        #expect(savePanel.suggestedNames == ["shown.txt"])
    }

    @Test("A second download waiting on an open save panel is refused")
    func oneQuestionAtATime() async throws {
        let savePanel = SavePanelStub()
        let shown = try await Self.show(savePanel)
        defer { shown.close() }

        let first = try shown.file("first.txt")
        savePanel.answer = first
        savePanel.isHolding = true
        try await Self.click(shown.page, href: Self.blob("first"), name: "first.txt")
        try await Self.eventually("first asked") { savePanel.suggestedNames == ["first.txt"] }
        try await Self.click(shown.page, href: Self.blob("second"), name: "second.txt")
        try await NectoWebViewSecurityTests.wait(shown.page, for: "true")
        savePanel.isHolding = false
        try await Self.eventually("first saved") { Self.text(first) == "first" }

        let third = try shown.file("third.txt")
        savePanel.answer = third
        try await Self.click(shown.page, href: Self.blob("third"), name: "third.txt")
        try await Self.eventually("third saved") { Self.text(third) == "third" }
        #expect(savePanel.suggestedNames == ["first.txt", "third.txt"])
    }

    @Test("Only a data URL or a blob URL from the panel's own origin counts as its file")
    func panelFiles() throws {
        let host = "panel-host"
        func counts(_ string: String) throws -> Bool {
            NectoBridgeCoordinator.isPanelFile(try #require(URL(string: string)), originHost: host)
        }
        #expect(try counts("data:text/plain,hello"))
        #expect(try counts("blob:necto-plugin://panel-host/00000000-0000-0000-0000-000000000000"))
        #expect(try !counts("blob:necto-plugin://another-host/00000000-0000-0000-0000-000000000000"))
        #expect(try !counts("blob:https://panel-host/00000000-0000-0000-0000-000000000000"))
        #expect(try !counts("blob:null/00000000-0000-0000-0000-000000000000"))
        #expect(try !counts("necto-plugin://panel-host/index.html"))
        #expect(try !counts("https://example.com/file.json"))
    }
}
