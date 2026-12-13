import DesignSystem
import Domain
import Store
import SwiftUI

struct CustomCategoriesRoute: Hashable {}

/// What the editor saves: a name as typed, a symbol and a family ink.
struct CategoryDraft: Equatable, Sendable {
    var name = ""
    var symbol = CategoryIconGroup.all[0].symbols[0]
    var family = CategoryFamily.lifestyle.rawValue

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Creates a category from the picker and returns its key; nil when it could not be saved.
typealias CreateCategory = (CategoryDraft) async -> String?

extension MonthModel {
    func addCategory(_ draft: CategoryDraft) async -> String? {
        await addCategory(name: draft.trimmedName, symbol: draft.symbol, family: draft.family)
    }
}

/// The user's own categories beside the built-in ones: add, rename, change symbol or ink, delete.
struct CustomCategoriesView: View {
    let model: MonthModel
    @State private var editing: Editing?
    @State private var deleting: CustomCategoryInfo?

    enum Editing: Identifiable {
        case new
        case existing(CustomCategoryInfo)
        var id: String {
            switch self {
            case .new: ""
            case .existing(let c): c.key
            }
        }
    }

    var body: some View {
        let categories = CustomCategories.shared.all
        WalletList {
            WalletSection {
                ForEach(categories, id: \.key) { c in
                    Button { editing = .existing(c) } label: {
                        Label {
                            Text(verbatim: c.name).foregroundStyle(Color.ink)
                        } icon: {
                            Image(systemName: c.symbol).foregroundStyle(CategoryStyle.ink(c.key))
                        }
                    }
                    .swipeActions {
                        Button { deleting = c } label: { Text("categories.delete", bundle: #bundle) }
                            .tint(.red)
                    }
                    .accessibilityAction(named: Text("categories.delete", bundle: #bundle)) { deleting = c }
                    .confirmDelete($deleting, for: c.key) { await model.deleteCategory($0.key) }
                }
            } footer: {
                if !categories.isEmpty { Text("categories.footer", bundle: #bundle) }
            }
        }
        .overlay {
            if categories.isEmpty {
                ContentUnavailableView {
                    Label { Text("categories.empty", bundle: #bundle) } icon: { Image(systemName: "square.grid.2x2") }
                } description: {
                    Text("categories.empty.note", bundle: #bundle)
                } actions: {
                    Button { editing = .new } label: { Text("categories.add", bundle: #bundle) }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color.onAccent)
                        .tint(Color.accent)
                }
            }
        }
        .navigationTitle(Text("categories.title", bundle: #bundle))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = .new } label: {
                    Label { Text("categories.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
                }
            }
        }
        .sheet(item: $editing) { editing in
            switch editing {
            case .new:
                CategoryEditor(editing: nil) { await model.addCategory($0) != nil }
            case .existing(let c):
                CategoryEditor(editing: c) { draft in
                    await model.updateCategory(c.key, name: draft.trimmedName, symbol: draft.symbol, family: draft.family)
                } delete: {
                    await model.deleteCategory(c.key)
                }
            }
        }
    }
}

/// Name, symbol and family ink of one of the user's categories. The name is shown as typed in every language.
struct CategoryEditor: View {
    let editing: CustomCategoryInfo?
    let save: (CategoryDraft) async -> Bool
    var delete: (() async -> Void)?
    @State private var draft = CategoryDraft()
    @State private var failed = false
    @State private var deleting: CustomCategoryInfo?
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(editing: CustomCategoryInfo?, save: @escaping (CategoryDraft) async -> Bool, delete: (() async -> Void)? = nil) {
        self.editing = editing
        self.save = save
        self.delete = delete
        if let editing {
            _draft = State(initialValue: CategoryDraft(name: editing.name, symbol: editing.symbol, family: editing.family))
        }
    }

    private var ink: Color { CategoryFamily(rawValue: draft.family)?.ink ?? .accent }

    var body: some View {
        NavigationStack {
            WalletForm {
                WalletSection {
                    HStack(spacing: 12) {
                        Image(systemName: draft.symbol)
                            .font(.title3)
                            .foregroundStyle(ink)
                            .frame(width: 32)
                            .accessibilityHidden(true)
                        TextField(text: $draft.name) { Text("categories.name", bundle: #bundle) }
                            .focused($nameFocused)
                            .submitLabel(.done)
                    }
                } footer: {
                    if failed { Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber) }
                }
                WalletSection {
                    Picker(selection: $draft.family) {
                        ForEach(CategoryFamily.allCases, id: \.rawValue) { family in
                            Label {
                                Text(family.name)
                            } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(family.ink)
                            }
                            .tag(family.rawValue)
                        }
                    } label: {
                        Text("categories.family", bundle: #bundle)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("categories.family", bundle: #bundle)
                }
                WalletSection {
                    ForEach(CategoryIconGroup.all) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.name)
                                .font(.footnote)
                                .foregroundStyle(Color.textSecondary)
                                .accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                                ForEach(group.symbols, id: \.self) { symbol in
                                    let chosen = symbol == draft.symbol
                                    Button { draft.symbol = symbol } label: {
                                        Image(systemName: symbol)
                                            .font(.title3)
                                            .frame(minWidth: 44, minHeight: 44)
                                            .foregroundStyle(chosen ? ink : Color.ink.opacity(0.6))
                                            .background(chosen ? ink.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
                                            .contentShape(.rect(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(CategoryIconGroup.name(of: symbol))
                                    .accessibilityAddTraits(chosen ? .isSelected : [])
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowSeparator(.hidden)
                    }
                } header: {
                    Text("categories.symbol", bundle: #bundle)
                }
                if let editing, delete != nil {
                    Section {
                        Button(role: .destructive) { deleting = editing } label: { Text("categories.delete", bundle: #bundle) }
                            .confirmDelete($deleting, for: editing.key) { _ in
                                await delete?()
                                dismiss()
                            }
                    }
                }
            }
            .navigationTitle(editing == nil ? Text("categories.new", bundle: #bundle) : Text("categories.edit", bundle: #bundle))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        Task {
                            if await save(draft) { dismiss() } else { failed = true }
                        }
                    }
                    .disabled(draft.trimmedName.isEmpty)
                }
            }
            .onAppear { if editing == nil { nameFocused = true } }
        }
    }
}

extension View {
    /// Asks before a user's category goes; its rows move to Other. Attach it to the row or button that asks, so the popover anchors there.
    func confirmDelete(_ category: Binding<CustomCategoryInfo?>, for key: String, perform: @escaping (CustomCategoryInfo) async -> Void) -> some View {
        confirmationDialog(
            Text("categories.delete.confirm \(category.wrappedValue?.name ?? "")", bundle: #bundle),
            isPresented: Binding(
                get: { category.wrappedValue?.key == key }, set: { if !$0, category.wrappedValue?.key == key { category.wrappedValue = nil } }),
            titleVisibility: .visible, presenting: category.wrappedValue
        ) { c in
            Button(role: .destructive) { Task { await perform(c) } } label: { Text("categories.delete.action", bundle: #bundle) }
        } message: { _ in
            Text("categories.delete.message", bundle: #bundle)
        }
    }
}

#Preview("Your categories") {
    let store = try! Store.sample()
    _ = try! store.addCustomCategory(name: "Coffee", symbol: "cup.and.saucer.fill", family: "lifestyle")
    _ = try! store.addCustomCategory(name: "Car", symbol: "car.fill", family: "essentials")
    let model = MonthModel(store: store)
    return NavigationStack { CustomCategoriesView(model: model) }
        .task { await model.reload() }
}

#Preview("Your categories, empty, uk, largest text") {
    NavigationStack { CustomCategoriesView(model: MonthModel(store: try! .inMemory())) }
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("New category") {
    CategoryEditor(editing: nil) { _ in true }
}

#Preview("Edit category, uk, largest text") {
    CategoryEditor(editing: CustomCategoryInfo(key: "custom.x", name: "Кава", symbol: "cup.and.saucer.fill", family: "lifestyle")) { _ in true } delete: {}
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}
