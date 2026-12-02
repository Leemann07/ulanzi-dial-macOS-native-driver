struct ProfileSidebarSelection: Equatable {
    private(set) var ids: Set<String> = []
    private(set) var primaryID: String?
    private var anchor: String?

    init(primaryID: String? = nil) {
        select(primaryID)
    }

    mutating func select(_ id: String?) {
        ids = id.map { [$0] } ?? []
        primaryID = id
        anchor = id
    }

    mutating func click(_ id: String, extending: Bool, toggling: Bool, order: [String]) {
        guard let end = order.firstIndex(of: id) else { return }
        if extending, let anchor, let start = order.firstIndex(of: anchor) {
            let range = order[min(start, end)...max(start, end)]
            ids = toggling ? ids.union(range) : Set(range)
            primaryID = id
        } else if toggling {
            if ids.remove(id) != nil {
                retainVisible(order)
            } else {
                ids.insert(id)
                primaryID = id
                anchor = id
            }
        } else {
            select(id)
        }
    }

    mutating func retainVisible(_ order: [String]) {
        ids.formIntersection(order)
        if primaryID.map(ids.contains) != true {
            primaryID = order.first(where: ids.contains)
        }
        if anchor.map(ids.contains) != true {
            anchor = primaryID
        }
    }
}
