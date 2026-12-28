import SwiftUI
import StrandDesign

// MARK: - Plans page

/// Workout plans as shelves: the plan being followed at the top, then a sideways-scrolling row per
/// category (your plans, Coach's, then the built-in templates). A row with nothing in it is hidden, so
/// new categories are just new rows. Tapping a plan opens it, with a tab per day.
struct TBPlansView: View {
    @Environment(TBGymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()
    @State private var creating = false

    private var mine: [TBWorkoutPlan] { gym.customPlans.filter { $0.level != "Coach" } }
    private var coach: [TBWorkoutPlan] { gym.customPlans.filter { $0.level == "Coach" } }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    hero
                    shelf("Your plans", mine, empty: "Plans you make or save from a workout show here.") {
                        Button { creating = true } label: { Label("New", systemImage: "plus") }
                            .font(.subheadline.weight(.semibold)).foregroundColor(.tbGold)
                    }
                    shelf("Made with Coach", coach, empty: "Ask Coach to build a plan around your lifts and it lands here.") {
                        EmptyView()
                    }
                    ForEach(TBWorkoutPlans.categories, id: \.self) { cat in
                        let plans = TBWorkoutPlans.builtIn.filter { $0.category == cat }
                        if !plans.isEmpty { shelf(cat, plans, empty: nil) { EmptyView() } }
                    }
                }
                .padding(.vertical, 12)
            }
            .background(Color.tbBg)
            .navigationTitle("Workout plans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: String.self) { id in
                TBPlanDetailView(planID: id, onLoadToday: { dismiss() })
            }
            .sheet(isPresented: $creating) {
                TBPlanEditView(original: nil) { id in path.append(id) }
                    .environment(gym)
            }
        }
    }

    // ── The plan being followed ──

    @ViewBuilder
    private var hero: some View {
        Group {
            if let plan = gym.activePlan, !plan.days.isEmpty {
                let next = gym.nextPlanDay
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        tbCaps("Following", .tbGold)
                        Spacer()
                        Text("Day \(next + 1) of \(plan.days.count)").font(.caption).foregroundColor(.tbMuted)
                    }
                    Button { path.append(plan.id) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(plan.title).font(.system(size: 19, weight: .bold)).foregroundColor(.tbText)
                                Text("Next: \(plan.days[next].name) · \(plan.days[next].items.count) exercises · ~\(gym.minutes(plan.days[next])) min")
                                    .font(.subheadline).foregroundColor(.tbMuted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(.tbMuted)
                        }
                    }
                    .buttonStyle(.plain)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(plan.days.enumerated()), id: \.offset) { i, d in
                                Text(d.name)
                                    .font(.caption.weight(i == next ? .semibold : .regular))
                                    .foregroundColor(i == next ? .tbOnGold : .tbText)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Capsule().fill(i == next ? Color.tbGold : Color.tbCardAlt))
                            }
                        }
                    }
                    Button {
                        gym.startPlanDay(next, on: Date())
                        dismiss()
                    } label: { Text("Load \(plan.days[next].name) today").frame(maxWidth: .infinity) }
                        .buttonStyle(TBPillButtonStyle(prominent: true))
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.tbGold.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.tbGold.opacity(0.45), lineWidth: 1))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    tbCaps("No plan yet")
                    Text("Pick one below to follow, or ask Coach to build one around your week.")
                        .font(.subheadline).foregroundColor(.tbMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(NoopPanelSurface(cornerRadius: 18))
            }
        }
        .padding(.horizontal, 16)
    }

    // ── A row ──

    @ViewBuilder
    private func shelf<Trailing: View>(_ title: String, _ plans: [TBWorkoutPlan], empty: String?,
                                       @ViewBuilder trailing: () -> Trailing) -> some View {
        if !plans.isEmpty || empty != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title).font(.headline).foregroundColor(.tbText)
                    Spacer()
                    trailing()
                }
                .padding(.horizontal, 16)
                if plans.isEmpty, let empty {
                    Text(empty).font(.footnote).foregroundColor(.tbMuted).padding(.horizontal, 16)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(plans) { plan in
                                Button { path.append(plan.id) } label: { card(plan) }
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
    }

    private func card(_ plan: TBWorkoutPlan) -> some View {
        let active = gym.activePlanID == plan.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(plan.title).font(.subheadline.weight(.semibold)).foregroundColor(.tbText)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if active { Image(systemName: "checkmark.circle.fill").foregroundColor(.tbGold).font(.caption) }
            }
            Text("\(plan.days.count) day\(plan.days.count == 1 ? "" : "s") · ~\(gym.minutes(plan)) min")
                .font(.caption).foregroundColor(.tbMuted)
            Spacer(minLength: 0)
            TBPlanLevelTag(level: plan.level)
        }
        .padding(11)
        .frame(width: 164, height: 104, alignment: .topLeading)
        .background(NoopPanelSurface(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(active ? Color.tbGold.opacity(0.6) : Color.clear, lineWidth: 1))
    }
}

/// The plan's level as a small coloured tag.
struct TBPlanLevelTag: View {
    let level: String

    private var color: Color {
        switch level {
        case "Beginner": StrandPalette.restGlow
        case "Intermediate": .tbCarbsC
        case "Advanced": StrandPalette.metricRose
        case "Coach": .tbGold
        default: .tbMuted
        }
    }

    var body: some View {
        Text(level)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16)))
    }
}

// MARK: - Plan detail

/// One plan: what it is, a tab per day with its exercises, and Follow / Edit / Duplicate / Delete.
struct TBPlanDetailView: View {
    let planID: String
    var onLoadToday: () -> Void = {}
    @Environment(TBGymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss
    @State private var dayIndex = 0
    @State private var editing = false
    @State private var confirmDelete = false

    private var plan: TBWorkoutPlan? { gym.allPlans.first { $0.id == planID } }

    var body: some View {
        Group {
            if let plan {
                content(plan)
            } else {
                Text("This plan was deleted.").foregroundColor(.tbMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(TBPageBackground())
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ plan: TBWorkoutPlan) -> some View {
        let own = gym.customPlans.contains { $0.id == plan.id }
        let active = gym.activePlanID == plan.id
        let index = min(dayIndex, max(plan.days.count - 1, 0))
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(plan.title).font(.system(size: 24, weight: .bold)).foregroundColor(.tbText)
                        if active { Image(systemName: "checkmark.circle.fill").foregroundColor(.tbGold) }
                    }
                    HStack(spacing: 6) {
                        TBPlanLevelTag(level: plan.level)
                        Text("\(plan.schedule) · ~\(gym.minutes(plan)) min a session").font(.caption).foregroundColor(.tbMuted)
                    }
                    if !plan.blurb.isEmpty {
                        Text(plan.blurb).font(.subheadline).foregroundColor(.tbMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !plan.days.isEmpty {
                    dayTabs(plan, selected: index)
                    exercises(plan.days[index])
                }

                VStack(spacing: 10) {
                    if active {
                        if !plan.days.isEmpty {
                            Button {
                                gym.startPlanDay(index, on: Date())
                                onLoadToday()
                            } label: { Text("Load \(plan.days[index].name) today").frame(maxWidth: .infinity) }
                                .buttonStyle(TBPillButtonStyle(prominent: true))
                        }
                        Button("Stop following") { gym.startPlan(nil) }
                            .buttonStyle(TBPillButtonStyle())
                    } else {
                        Button { gym.startPlan(plan) } label: { Text("Follow this plan").frame(maxWidth: .infinity) }
                            .buttonStyle(TBPillButtonStyle(prominent: true))
                    }
                    HStack(spacing: 10) {
                        Button { editing = true } label: { Label("Edit", systemImage: "pencil").frame(maxWidth: .infinity) }
                            .buttonStyle(TBPillButtonStyle(compact: true))
                        Button {
                            var copy = plan
                            copy.title = plan.title + " copy"
                            gym.savePlanEdit(copy, editing: nil)
                        } label: { Label("Duplicate", systemImage: "plus.square.on.square").frame(maxWidth: .infinity) }
                            .buttonStyle(TBPillButtonStyle(compact: true))
                        if own {
                            Button { confirmDelete = true } label: {
                                Label("Delete", systemImage: "trash").foregroundColor(.tbLossRed).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(TBPillButtonStyle(compact: true))
                        }
                    }
                    if !own {
                        Text("A built-in plan. Editing it saves your own copy.").font(.caption).foregroundColor(.tbMuted)
                    }
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .sheet(isPresented: $editing) {
            TBPlanEditView(original: plan) { _ in }
                .environment(gym)
        }
        .confirmationDialog("Delete \(plan.title)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete plan", role: .destructive) {
                gym.deletePlan(plan.id)
                dismiss()
            }
        }
    }

    /// A tab per day. Up to four share the width; more scroll.
    @ViewBuilder
    private func dayTabs(_ plan: TBWorkoutPlan, selected: Int) -> some View {
        if plan.days.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(plan.days.enumerated()), id: \.offset) { i, d in
                        Button { withAnimation(.easeOut(duration: 0.15)) { dayIndex = i } } label: {
                            Text(d.name)
                                .font(.subheadline.weight(i == selected ? .semibold : .regular))
                                .foregroundColor(i == selected ? .tbText : .tbMuted)
                                .lineLimit(1)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .frame(minWidth: plan.days.count <= 4 ? 72 : nil)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(i == selected ? Color.tbCardAlt : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.tbTrack))
            }
        }
    }

    private func exercises(_ day: TBPlanDay) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                tbCaps(day.name)
                Spacer()
                Text("~\(gym.minutes(day)) min").font(.caption).foregroundColor(.tbMuted)
            }
            .padding(.bottom, 8)
            ForEach(Array(day.items.enumerated()), id: \.offset) { i, item in
                let def = gym.exercise(item.name)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.subheadline.weight(.semibold)).foregroundColor(.tbText)
                        Text(def.isCardio ? "Cardio" : def.muscle).font(.caption).foregroundColor(.tbMuted)
                    }
                    Spacer()
                    Text(def.isCardio ? "\(item.target) min" : "\(item.target) sets · \(def.repLow)–\(def.repHigh)")
                        .font(.subheadline).monospacedDigit().foregroundColor(.tbMuted)
                }
                .padding(.vertical, 8)
                if i < day.items.count - 1 { Divider().overlay(Color.tbStroke) }
            }
        }
        .padding(14)
        .background(NoopPanelSurface(cornerRadius: 18))
    }
}

// MARK: - Editing

/// Makes a new plan or edits one: title, schedule, and its days with exercises and sets. A built-in
/// plan is saved as your own copy. Days and exercises carry their own ids while editing, so removing
/// one never leaves a row bound to an index that is gone.
struct TBPlanEditView: View {
    let original: TBWorkoutPlan?
    var onSaved: (String) -> Void
    @Environment(TBGymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var schedule = ""
    @State private var blurb = ""
    @State private var days: [EditDay] = []
    @State private var loaded = false

    struct EditItem: Identifiable {
        let id = UUID()
        var name: String
        var target: Int
    }

    struct EditDay: Identifiable {
        let id = UUID()
        var name: String
        var items: [EditItem]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $title)
                    TextField("Schedule, e.g. 3 days a week", text: $schedule)
                    TextField("Notes (optional)", text: $blurb, axis: .vertical).lineLimit(1...3)
                }
                .listRowBackground(Color.tbCard)

                ForEach($days) { $day in
                    Section {
                        TextField("Day name", text: $day.name).font(.headline)
                        ForEach($day.items) { $item in
                            let cardio = gym.exercise(item.name).isCardio
                            Stepper(value: $item.target, in: 1...(cardio ? 180 : 10), step: cardio ? 5 : 1) {
                                HStack {
                                    Text(item.name)
                                    Spacer()
                                    Text(cardio ? "\(item.target) min" : "\(item.target) sets").foregroundColor(.tbMuted).monospacedDigit()
                                }
                            }
                        }
                        .onDelete { $day.wrappedValue.items.remove(atOffsets: $0) }
                        .onMove { $day.wrappedValue.items.move(fromOffsets: $0, toOffset: $1) }
                        addExerciseMenu(day.id)
                        Button("Remove this day", role: .destructive) {
                            let id = day.id
                            days.removeAll { $0.id == id }
                        }
                        .font(.footnote)
                    }
                    .listRowBackground(Color.tbCard)
                }

                Section {
                    Button {
                        days.append(EditDay(name: "Day \(days.count + 1)", items: []))
                    } label: { Label("Add a day", systemImage: "plus") }
                }
                .listRowBackground(Color.tbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .scrollDismissesKeyboard(.interactively)
            .environment(\.editMode, .constant(.active))
            .navigationTitle(original == nil ? "New plan" : "Edit plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty
                                  || days.isEmpty || days.contains { $0.items.isEmpty })
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let original {
                    title = original.title
                    schedule = original.schedule
                    blurb = original.blurb
                    days = original.days.map { d in
                        EditDay(name: d.name, items: d.items.map { EditItem(name: $0.name, target: $0.target) })
                    }
                } else {
                    days = [EditDay(name: "Day 1", items: [])]
                }
            }
        }
    }

    /// The exercise list by muscle group, to add one to a day.
    private func addExerciseMenu(_ dayID: UUID) -> some View {
        Menu {
            ForEach(TBGymStore.muscles, id: \.self) { muscle in
                let list = gym.allExercises.filter { $0.muscle == muscle }
                if !list.isEmpty {
                    Menu(muscle) {
                        ForEach(list) { e in
                            Button(e.name) {
                                guard let i = days.firstIndex(where: { $0.id == dayID }) else { return }
                                days[i].items.append(EditItem(name: e.name, target: e.isCardio ? 20 : 3))
                            }
                        }
                    }
                }
            }
        } label: { Label("Add exercise", systemImage: "plus.circle").foregroundColor(.tbGold) }
    }

    private func save() {
        var plan = original ?? TBWorkoutPlan(id: "", title: "", schedule: "", level: "Custom", blurb: "", days: [])
        plan.title = title.trimmingCharacters(in: .whitespaces)
        plan.schedule = schedule.trimmingCharacters(in: .whitespaces).isEmpty
            ? "\(days.count) day\(days.count == 1 ? "" : "s") a week" : schedule
        plan.blurb = blurb
        plan.days = days.map { d in TBPlanDay(name: d.name, items: d.items.map { TBPlanItem(name: $0.name, target: $0.target) }) }
        let id = gym.savePlanEdit(plan, editing: original)
        dismiss()
        onSaved(id)
    }
}
