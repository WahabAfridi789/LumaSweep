import SwiftUI

struct QueryKey: Equatable {
    let id: UUID
    let exclusions: UInt64
    let query: FileQuery
    var instant: Bool {
        exclusions == 0 && !query.filtersType && query.folder == nil && query.text.isEmpty && query.order == .size
    }
}

// Changing search/sort or snapshot identity cancels both the debounce and its
// worker. Old results can never be selected under a new query.
struct QueryPane<Value,Content:View>: View {
    let key: QueryKey
    let instant: Value?
    let fetch: () throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var completed: (QueryKey,Value)?
    @State private var failure: (QueryKey,String)?
    var body: some View {
        Group {
            if let value = instant ?? (completed?.0 == key ? completed?.1 : nil) {
                content(value)
            } else if let failure, failure.0 == key {
                Text(failure.1).foregroundStyle(.secondary).padding()
            } else {
                ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.task(id:key) {
            guard instant == nil, completed?.0 != key else { return }
            do {
                if !key.query.text.isEmpty { try await Task.sleep(for:.milliseconds(130)) }
                try Task.checkCancellation()
                let work = fetch
                let worker = Task.detached(priority:.userInitiated) { try work() }
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                completed = (key,result)
            } catch is CancellationError { }
            catch { if !Task.isCancelled { failure = (key,error.localizedDescription) } }
        }
    }
}
