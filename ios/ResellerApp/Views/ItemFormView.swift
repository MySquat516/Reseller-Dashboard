import PhotosUI
import SwiftUI

/// Formular zum Anlegen (`item == nil`) und Bearbeiten, mit Fotos.
struct ItemFormView: View {
    @Environment(ItemStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private let item: Item?
    /// UUID für einen neuen Artikel: einmal vergeben, damit ein erneuter Versuch keinen doppelten Artikel anlegt.
    @State private var newID = UUID()
    @State private var draft: ItemDraft
    @State private var photos: PhotoEditor
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isPreparingPhotos = false
    @State private var photoMessage: String?
    /// Sortieren der Fotos: Ziehen ohne Bearbeiten-Modus klappt im Formular nicht zuverlässig (auf dem iPhone getestet).
    @State private var editMode: EditMode = .inactive
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(item: Item?) {
        self.item = item
        _draft = State(initialValue: ItemDraft(item: item))
        _photos = State(initialValue: PhotoEditor(images: item?.images ?? []))
    }

    private var conditionOptions: [String] {
        var options = ["Neu mit Etikett", "Neu", "Sehr gut", "Gut", "Zufriedenstellend"]
        if !draft.condition.isEmpty && !options.contains(draft.condition) {
            options.insert(draft.condition, at: 0)
        }
        return options
    }

    var body: some View {
        Form {
            photoSection

            Section("Artikel") {
                TextField("Titel", text: $draft.title)
                TextField("Beschreibung", text: $draft.description, axis: .vertical)
                    .lineLimit(2...6)
                TextField("Größe", text: $draft.size)
                TextField("Kategorie", text: $draft.category)
                TextField("Marke", text: $draft.brand)
                Picker("Zustand", selection: $draft.condition) {
                    Text("–").tag("")
                    ForEach(conditionOptions, id: \.self) { Text($0).tag($0) }
                }
            }

            Section("Status") {
                Picker("Status", selection: $draft.status) {
                    ForEach(ItemStatus.allCases) { Text($0.label).tag($0) }
                }
            }

            Section("Preise") {
                moneyField("Einkaufspreis", $draft.purchasePrice)
                OptionalDateField(title: "Gekauft am", date: $draft.purchaseDate)
                moneyField("Einstellpreis", $draft.listingPrice)
                OptionalDateField(title: "Online seit", date: $draft.listedDate)
                moneyField("Verkaufspreis", $draft.soldPrice)
                OptionalDateField(title: "Verkauft am", date: $draft.soldDate)
            }

            if draft.soldBeforeListed || draft.hasInvalidNumbers {
                Section {
                    if draft.soldBeforeListed {
                        Label(
                            "„Verkauft am“ liegt vor „Online seit“. Speichern klappt, aber die Standzeit wird für diesen Artikel nicht berechnet.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.footnote)
                        .foregroundStyle(Color.warn)
                    }
                    if draft.hasInvalidNumbers {
                        Label("Mindestens ein Preisfeld enthält keine gültige Zahl.", systemImage: "xmark.octagon")
                            .font(.footnote)
                            .foregroundStyle(Color.bad)
                    }
                }
            }

            Section("Verkauf") {
                TextField("Plattform (Vinted, eBay …)", text: $draft.platform)
                TextField("Käufer", text: $draft.buyer)
                TextField("Zahlungsart (PayPal, Überweisung …)", text: $draft.paymentMethod)
                Picker("Zahlungsstatus", selection: $draft.paymentStatus) {
                    Text("Offen").tag("offen")
                    Text("Bezahlt").tag("bezahlt")
                }
                .pickerStyle(.segmented)
            }

            Section("Kosten") {
                moneyField("Gebühren", $draft.fees)
                moneyField("Versandkosten", $draft.shippingCost)
            }

            Section("Versand") {
                TextField("Versandanbieter (DHL, Hermes …)", text: $draft.carrier)
                TextField("Sendungsnummer", text: $draft.trackingNumber)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("Notizen") {
                TextField("Notizen", text: $draft.notes, axis: .vertical)
                    .lineLimit(2...6)
            }

            if let profit = draft.profit {
                Section("Ergebnis") {
                    LabeledContent("Gewinn") {
                        Text(profit.eur).bold().foregroundStyle(profit < 0 ? Color.bad : Color.primary)
                    }
                    if let margin = draft.margin {
                        LabeledContent("Marge", value: margin.percentText)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(item == nil ? "Neuer Artikel" : "Bearbeiten")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: draft.soldPrice) { _, _ in
            draft.applySoldPriceRule()
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Abbrechen") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if isSaving {
                    ProgressView()
                } else {
                    Button("Speichern") { Task { await save() } }
                        .disabled(!draft.canSave || isPreparingPhotos)
                }
            }
        }
        .environment(\.editMode, $editMode)
        .onChange(of: photos.photos.count) { _, count in
            if count < 2 { editMode = .inactive }
        }
        .interactiveDismissDisabled(isSaving || isPreparingPhotos)
        .onChange(of: pickerItems) { _, selected in
            guard !selected.isEmpty else { return }
            Task { await addPhotos(selected) }
        }
        .alert(
            "Speichern fehlgeschlagen",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            // Ein erneuter Versuch erledigt nur, was noch fehlt (z. B. die restlichen Fotos).
            Button("Erneut versuchen") { Task { await save() } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Fotos

    private var photoSection: some View {
        Section {
            ForEach(Array(photos.photos.enumerated()), id: \.element.id) { index, photo in
                HStack(spacing: 12) {
                    photoPreview(photo)
                        .frame(width: 56, height: 56)
                        .background(Color.secondary.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(index == 0 ? "Titelbild" : "Foto \(index + 1)")
                        if case .new = photo {
                            Text("Wird beim Speichern hinzugefügt").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .onDelete { photos.remove(atOffsets: $0) }
            .onMove { photos.move(fromOffsets: $0, toOffset: $1) }

            if isPreparingPhotos {
                HStack {
                    ProgressView()
                    Text("Fotos werden vorbereitet …").foregroundStyle(.secondary)
                }
            } else if photos.remainingSlots > 0 {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: photos.remainingSlots,
                    selectionBehavior: .ordered,
                    matching: .images
                ) {
                    Label("Fotos hinzufügen", systemImage: "photo.badge.plus")
                }
            }

            if let photoMessage {
                Label(photoMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Color.warn)
            }
        } header: {
            HStack {
                Text("Fotos")
                Spacer()
                if photos.photos.count > 1 {
                    Button(editMode.isEditing ? "Fertig" : "Sortieren") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                    .font(.subheadline.weight(editMode.isEditing ? .semibold : .regular))
                    .textCase(nil)
                }
            }
        } footer: {
            if editMode.isEditing {
                Text("Fotos an den Griffen rechts verschieben. Das erste Foto ist das Titelbild.")
            } else if photos.photos.count > 1 {
                Text("Das erste Foto ist das Titelbild. Zum Entfernen nach links wischen.")
            } else if photos.remainingSlots == 0 {
                Text("Höchstens \(PhotoEditor.maxCount) Fotos pro Artikel.")
            }
        }
        .disabled(isSaving)
    }

    @ViewBuilder private func photoPreview(_ photo: PhotoEditor.Photo) -> some View {
        switch photo {
        case .saved(let image):
            PhotoView(url: store.imageURL(for: image), maxPixel: 168)
        case .new(let new):
            if let preview = new.preview {
                Image(decorative: preview, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
    }

    /// Lädt die ausgewählten Fotos und bereitet sie auf (1800 px, JPEG). Gespeichert wird erst mit „Speichern“.
    private func addPhotos(_ selected: [PhotosPickerItem]) async {
        isPreparingPhotos = true
        photoMessage = nil
        var failed = 0
        var skipped = 0
        for pickerItem in selected {
            guard photos.remainingSlots > 0 else {
                skipped += 1
                continue
            }
            do {
                guard let data = try await pickerItem.loadTransferable(type: Data.self) else {
                    failed += 1
                    continue
                }
                let prepared = try await ImageProcessing.prepare(data)
                photos.add([PhotoEditor.NewPhoto(jpeg: prepared.jpeg, preview: prepared.preview)])
            } catch {
                failed += 1
            }
        }
        var notes: [String] = []
        if failed > 0 { notes.append(failed == 1 ? "1 Foto konnte nicht geladen werden." : "\(failed) Fotos konnten nicht geladen werden.") }
        if skipped > 0 { notes.append("Höchstens \(PhotoEditor.maxCount) Fotos pro Artikel, \(skipped) nicht übernommen.") }
        photoMessage = notes.isEmpty ? nil : notes.joined(separator: " ")
        pickerItems = []
        isPreparingPhotos = false
    }

    private func moneyField(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0,00", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                Text("€").foregroundStyle(.secondary)
            }
            .frame(maxWidth: 160)
        }
    }

    private func save() async {
        editMode = .inactive
        isSaving = true
        defer { isSaving = false }
        do {
            try await store.save(item, newID: newID, input: draft.makeInput(), photos: photos)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
