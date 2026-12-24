import SwiftUI
import SwiftData
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

// MARK: - Export Actions & Export Tab Content

extension DiveDetailView {

    var xmlExportTabContent: some View {
        XMLExportTabView(dive: dive)
    }

    var uddfExportTabContent: some View {
        UDDFExportTabView(dive: dive)
    }

    /// Sanitised file-name–safe version of the dive site.
    func makeExportFileName(extension ext: String) -> String {
        DiveExportFileName.make(for: dive, extension: ext)
    }

    func exportToXML() {
        exportDive(as: .blueDiveXML)
    }

    func exportToUDDF() {
        exportDive(as: .uddf)
    }

    func exportToPDF() {
        exportDive(as: .pdf)
    }

    private func exportDive(as format: DiveFileExport) {
        // currentDives is sorted by timestamp desc (same order DiveDataFeeder's @Query delivers),
        // without any dive deleted since (the PDF reads every dive's attributes for the trips).
        guard let data = format.data(for: dive, allDives: store.currentDives) else { return }
        let fileName = makeExportFileName(extension: format.fileExtension)

        #if os(macOS)
        format.save(data, fileName: fileName)
        #else
        exportDocument = ExportableFileDocument(data: data)
        exportFileName = fileName
        exportContentType = format.contentType
        showFileExporter = true
        #endif
    }
}

/// A one-dive export file (BlueDive XML, UDDF or PDF), shared by the dive page's export menu
/// and the dive list's Options.
enum DiveFileExport {
    case blueDiveXML
    case uddf
    case pdf

    var fileExtension: String {
        switch self {
        case .blueDiveXML: return "bluedive"
        case .uddf: return "uddf"
        case .pdf: return "pdf"
        }
    }

    /// The type given to the iOS file exporter.
    var contentType: UTType {
        switch self {
        case .blueDiveXML: return .blueDiveXML
        case .uddf: return .uddf
        case .pdf: return .pdf
        }
    }

    /// The file's contents. `allDives` (read only for the PDF, whose trip pages need them) is
    /// every dive, newest first, without any dive deleted since (`DiveStore.currentDives`).
    @MainActor
    func data(for dive: Dive, allDives: @autoclosure () -> [Dive]) -> Data? {
        switch self {
        case .blueDiveXML:
            return BlueDiveXMLExporter.generateXML(for: dive).data(using: .utf8)
        case .uddf:
            return BlueDiveUDDFExporter.generateUDDF(for: dive).data(using: .utf8)
        case .pdf:
            return PDFDiveLogbook.generatePDF(for: dive, allDives: allDives())
        }
    }

    #if os(macOS)
    /// Saves the file through a save panel.
    @MainActor
    func save(_ data: Data, fileName: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        switch self {
        case .blueDiveXML: panel.allowedContentTypes = [.blueDiveXML]
        case .uddf: panel.allowedContentTypes = [.xml]
        case .pdf: panel.allowedContentTypes = [.pdf]
        }
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? data.write(to: url)
        }
    }
    #endif
}

/// The file name of a one-dive export ("BlueDive_2026-01-10_Site.uddf"), shared by the dive
/// page's export menu and the XML and UDDF export tabs.
enum DiveExportFileName {
    static func make(for dive: Dive, extension ext: String) -> String {
        let formatter = DateFormatter()
        // A fixed format: Gregorian digits whatever the region's calendar (a Buddhist or Japanese
        // calendar would otherwise give "2569-01-10").
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        // The dive computer's clock day (the dive's import offset, else the device's zone).
        formatter.timeZone = dive.importTimeZone
        let datePart = formatter.string(from: dive.timestamp)
        let sitePart = dive.siteName.isEmpty ? dive.location : dive.siteName
        let safeSite = sitePart
            .components(separatedBy: .init(charactersIn: "/\\:*?\"<>|"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return "BlueDive_\(datePart)_\(safeSite).\(ext)"
    }
}
