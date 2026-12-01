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
        let xmlString = BlueDiveXMLExporter.generateXML(for: dive)
        guard let data = xmlString.data(using: .utf8) else { return }
        let fileName = makeExportFileName(extension: "bluedive")

        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [.blueDiveXML]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? data.write(to: url)
        }
        #else
        exportDocument = ExportableFileDocument(data: data)
        exportFileName = fileName
        exportContentType = .blueDiveXML
        showFileExporter = true
        #endif
    }

    func exportToUDDF() {
        let uddfString = BlueDiveUDDFExporter.generateUDDF(for: dive)
        guard let data = uddfString.data(using: .utf8) else { return }
        let fileName = makeExportFileName(extension: "uddf")

        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [.xml]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? data.write(to: url)
        }
        #else
        exportDocument = ExportableFileDocument(data: data)
        exportFileName = fileName
        exportContentType = .uddf
        showFileExporter = true
        #endif
    }

    func exportToPDF() {
        // currentDives is sorted by timestamp desc (same order DiveDataFeeder's @Query delivers),
        // without any dive deleted since (the PDF reads every dive's attributes for the trips).
        guard let data = PDFDiveLogbook.generatePDF(for: dive, allDives: store.currentDives) else { return }
        let fileName = makeExportFileName(extension: "pdf")

        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? data.write(to: url)
        }
        #else
        exportDocument = ExportableFileDocument(data: data)
        exportFileName = fileName
        exportContentType = .pdf
        showFileExporter = true
        #endif
    }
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
