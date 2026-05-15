import SwiftUI
internal import Combine

// MARK: - 1. Модель данных
enum NoteStatus {
    case localOnly, synced, onServer
}

struct Note: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var content: String
    var status: NoteStatus = .localOnly
}

// MARK: - 2. Настройки приложения
class AppSettings: ObservableObject {
    @Published var useRemoteServer: Bool {
        didSet { UserDefaults.standard.set(useRemoteServer, forKey: "useRemote") }
    }
    @Published var serverAddress: String {
        didSet { UserDefaults.standard.set(serverAddress, forKey: "serverAddr") }
    }
    init() {
        self.useRemoteServer = UserDefaults.standard.bool(forKey: "useRemote")
        self.serverAddress = UserDefaults.standard.string(forKey: "serverAddr") ?? "http://127.0.0.1:5000"
    }
}

// MARK: - 3. Управление данными (ViewModel)
class NoteViewModel: ObservableObject {
    @Published var notes: [Note] = []
    private let fileManager = FileManager.default
    var documentsDirectory: URL { fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    func refreshAll(settings: AppSettings) async {
        let local = loadLocalFiles()
        
        await MainActor.run {
            self.notes = local
        }
        
        if settings.useRemoteServer {
            guard let url = URL(string: "\(settings.serverAddress)/list") else { return }
            
            do {
                // ИСПРАВЛЕНО: Изменено с 'with:' на 'from:' для соответствия API iOS 15
                let (data, _) = try await URLSession.shared.data(from: url)
                if let remoteNames = try? JSONDecoder().decode([String].self, from: data) {
                    
                    await MainActor.run {
                        var combined = local
                        for name in remoteNames {
                            if let idx = combined.firstIndex(where: { $0.name == name }) {
                                combined[idx].status = .synced
                            } else {
                                combined.append(Note(name: name, content: "", status: .onServer))
                            }
                        }
                        self.notes = combined.sorted { $0.name < $1.name }
                    }
                }
            } catch {
                print("Ошибка синхронизации с сервером: \(error.localizedDescription)")
            }
        }
    }

    private func loadLocalFiles() -> [Note] {
        let files = (try? fileManager.contentsOfDirectory(at: documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "txt" }.map { url in
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return Note(name: url.deletingPathExtension().lastPathComponent, content: text, status: .localOnly)
        }
    }

    func saveLocally(name: String, content: String, settings: AppSettings) {
        let url = documentsDirectory.appendingPathComponent("\(name).txt")
        try? content.write(to: url, atomically: true, encoding: .utf8)
        Task { await refreshAll(settings: settings) }
    }

    func deleteLocally(name: String, settings: AppSettings) {
        let url = documentsDirectory.appendingPathComponent("\(name).txt")
        try? fileManager.removeItem(at: url)
        Task { await refreshAll(settings: settings) }
    }

    func uploadToServer(name: String, content: String, settings: AppSettings) {
        guard let url = URL(string: "\(settings.serverAddress)/upload") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["filename": name, "text": content])
        
        URLSession.shared.dataTask(with: request) { _, _, _ in
            Task { await self.refreshAll(settings: settings) }
        }.resume()
    }

    func downloadFromServer(name: String, settings: AppSettings, completion: @escaping (String) -> Void) {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let url = URL(string: "\(settings.serverAddress)/download?file=\(encoded).txt") else { return }
        
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let data = data, let text = String(data: data, encoding: .utf8) {
                DispatchQueue.main.async {
                    let fileURL = self.documentsDirectory.appendingPathComponent("\(name).txt")
                    try? text.write(to: fileURL, atomically: true, encoding: .utf8)
                    completion(text)
                    Task { await self.refreshAll(settings: settings) }
                }
            }
        }.resume()
    }

    func deleteFromServer(name: String, settings: AppSettings) {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let url = URL(string: "\(settings.serverAddress)/delete?file=\(encoded).txt") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        
        URLSession.shared.dataTask(with: request) { _, _, _ in
            Task { await self.refreshAll(settings: settings) }
        }.resume()
    }
}

// MARK: - 4. UI Компоненты
struct StatusIcon: View {
    let status: NoteStatus
    var body: some View {
        switch status {
        case .localOnly:
            Image(systemName: "iphone")
                .foregroundColor(.gray)
                .font(.subheadline)
        case .synced:
            Image(systemName: "checkmark.icloud.fill")
                .foregroundColor(.blue)
                .font(.subheadline)
        case .onServer:
            Image(systemName: "icloud.and.arrow.down")
                .foregroundColor(.orange)
                .font(.subheadline)
        }
    }
}

struct EditorView: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var viewModel: NoteViewModel
    @ObservedObject var settings: AppSettings
    @State var name: String
    @State var text: String
    @State private var showingDeleteDialog = false

    var body: some View {
        VStack(spacing: 0) {
            TextField("Название заметки", text: $name).font(.title2.bold()).padding()
            Divider()
            TextEditor(text: $text).padding(8)
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if !name.isEmpty {
                    Button(role: .destructive) { showingDeleteDialog = true } label: { Image(systemName: "trash").foregroundColor(.red) }
                }
                if settings.useRemoteServer && !name.isEmpty {
                    Button { viewModel.downloadFromServer(name: name, settings: settings) { self.text = $0 } } label: { Image(systemName: "icloud.and.arrow.down") }
                    Button { viewModel.uploadToServer(name: name, content: text, settings: settings) } label: { Image(systemName: "icloud.and.arrow.up") }
                }
                Button("Готово") {
                    if !name.isEmpty { viewModel.saveLocally(name: name, content: text, settings: settings) }
                    dismiss()
                }
            }
        }
        .confirmationDialog("Удалить?", isPresented: $showingDeleteDialog, titleVisibility: .visible) {
            if settings.useRemoteServer {
                Button("Только на смартфоне", role: .destructive) { viewModel.deleteLocally(name: name, settings: settings); dismiss() }
                Button("Везде", role: .destructive) {
                    viewModel.deleteLocally(name: name, settings: settings)
                    viewModel.deleteFromServer(name: name, settings: settings)
                    dismiss()
                }
            } else {
                Button("Удалить", role: .destructive) { viewModel.deleteLocally(name: name, settings: settings); dismiss() }
            }
            Button("Отмена", role: .cancel) {}
        }
    }
}

struct ContentView: View {
    @StateObject private var viewModel = NoteViewModel()
    @StateObject private var settings = AppSettings()
    @State private var isCreating = false

    var body: some View {
        NavigationView {
            List(viewModel.notes) { note in
                NavigationLink(destination: EditorView(viewModel: viewModel, settings: settings, name: note.name, text: note.content)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note.name)
                                .font(.headline)
                            Text(note.status == .onServer ? "Доступно для скачивания" : note.content)
                                .font(.subheadline)
                                .lineLimit(1)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        StatusIcon(status: note.status)
                    }
                }
            }
            .navigationTitle("Блокнот")
            .refreshable {
                await viewModel.refreshAll(settings: settings)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { NavigationLink(destination: SettingsView(settings: settings)) { Image(systemName: "gear") } }
                ToolbarItem(placement: .navigationBarTrailing) { Button { isCreating = true } label: { Image(systemName: "plus") } }
            }
            .sheet(isPresented: $isCreating) { NavigationView { EditorView(viewModel: viewModel, settings: settings, name: "", text: "") } }
            .onAppear {
                Task {
                    await viewModel.refreshAll(settings: settings)
                }
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    var body: some View {
        Form {
            Section("Синхронизация") {
                Toggle("Использовать сервер", isOn: $settings.useRemoteServer)
                if settings.useRemoteServer {
                    TextField("Адрес сервера", text: $settings.serverAddress)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
            }
        }
        .navigationTitle("Настройки")
    }
}
