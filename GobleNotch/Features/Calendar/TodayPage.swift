import SwiftUI

/// Today page: interactive Calendar card (left) + Reminders card (right), glass-on-glass.
///   Calendar: tap a day → its events · click an event → opens in Calendar · Join for
///   Zoom/Meet/Teams links · "+" → quick add in plain words ("Lunch with Andi tomorrow 12").
///   Reminders: due today/overdue, tick to complete, quick add.
/// While a text field has focus the notch is held open (hovering away won't close it).
struct TodayPage: View {
    let calendar: CalendarService
    let shelf: ShelfStore
    @Environment(AppEnvironment.self) private var env
    @Environment(NotchViewModel.self) private var notch

    var body: some View {
        HStack(spacing: Tokens.Open.cardGap) {
            CalendarCard(calendar: calendar)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Group {
                switch env.settings.todaySide {
                case .reminders: RemindersCard(calendar: calendar)
                case .shelf: ShelfSummaryCard(shelf: shelf)
                }
            }
            .frame(width: 210).frame(maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - Calendar card

private struct CalendarCard: View {
    let calendar: CalendarService
    @Environment(AppEnvironment.self) private var env
    @Environment(NotchViewModel.self) private var notch
    @State private var adding = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionBar(title: Calendar.current.isDateInToday(calendar.selectedDay)
                       ? "Today" : calendar.selectedDay.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) {
                if calendar.authorized {
                    GlyphButton(systemName: adding ? "xmark" : "plus", size: 22, glyphSize: 10,
                                label: adding ? "Cancel" : "Add event") {
                        adding.toggle(); draft = ""
                        focused = adding
                    }
                }
            }
            if calendar.authorized {
                weekStrip
                if adding { quickAdd } else { eventList }
            } else {
                Button("Show my calendar") { calendar.requestAccess() }
                    .buttonStyle(.borderless).foregroundStyle(Tokens.Color.accentBlue)
                Spacer(minLength: 0)
            }
        }
        .padding(Tokens.Open.cardPadding)
        .glassCard()
        .onChange(of: focused) { _, f in notch.hold(f) }
        .onDisappear { if focused { notch.hold(false) } }
    }

    private var weekStrip: some View {
        HStack(spacing: 0) {
            ForEach(calendar.week, id: \.self) { day in
                let isToday = Calendar.current.isDateInToday(day)
                let isSelected = Calendar.current.isDate(day, inSameDayAs: calendar.selectedDay)
                Button { withAnimation(.notchQuick) { calendar.selectedDay = day } } label: {
                    VStack(spacing: 3) {
                        Text(day, format: .dateTime.weekday(.narrow)).font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Tokens.Color.textTertiary)
                        Text(day, format: .dateTime.day())
                            .font(.system(size: 11, weight: isToday || isSelected ? .bold : .regular)).monospacedDigit()
                            .foregroundStyle(isSelected ? .white : (isToday ? Tokens.Color.accentBlue : Tokens.Color.text))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(isSelected ? Tokens.Color.accentBlue : .clear))
                        Circle().fill(Tokens.Color.textSecondary).frame(width: 3, height: 3)
                            .opacity(calendar.events(on: day).isEmpty ? 0 : 1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var eventList: some View {
        let events = calendar.events(on: calendar.selectedDay)
        if events.isEmpty {
            Text("No events").font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
            Spacer(minLength: 0)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: Tokens.Spacing.xs) {
                    ForEach(events) { e in EventRow(event: e, calendar: calendar) }
                }
            }
        }
    }

    private var quickAdd: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            TextField("Lunch with Andi tomorrow 12", text: $draft)
                .textFieldStyle(.plain)
                .font(Tokens.Typography.body)
                .padding(.horizontal, Tokens.Spacing.s).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)))
                .focused($focused)
                .onSubmit(submit)
            Text("Type a title and when, in plain words. ↩ to add · default: \(calendar.selectedDay.formatted(.dateTime.weekday(.abbreviated).day())) 09:00")
                .font(.system(size: 10)).foregroundStyle(Tokens.Color.textTertiary)
            Spacer(minLength: 0)
        }
    }

    private func submit() {
        if let msg = calendar.quickAdd(draft) {
            env.showToast(msg)
            draft = ""
            adding = false
            focused = false
        } else {
            env.showToast("Couldn't add that event")
        }
    }
}

private struct EventRow: View {
    let event: DayEvent
    let calendar: CalendarService
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Tokens.Spacing.s) {
            Capsule().fill(event.color).frame(width: 3, height: 22)
            Text(event.isAllDay ? "All day" : event.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()))
                .font(Tokens.Typography.timecode).foregroundStyle(Tokens.Color.textSecondary)
                .frame(width: 42, alignment: .leading)
            Text(event.title).font(Tokens.Typography.body).foregroundStyle(Tokens.Color.text).lineLimit(1)
            Spacer(minLength: 0)
            if event.joinURL != nil {
                Button("Join") { calendar.join(event) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 20)
                    .background(Capsule().fill(Tokens.Color.accentGreen))
                    .accessibilityLabel("Join \(event.title)")
            }
        }
        .padding(.horizontal, Tokens.Spacing.xs).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hovering ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { calendar.open(event) }
        .help("Open in Calendar")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Reminders card

private struct RemindersCard: View {
    let calendar: CalendarService
    @Environment(NotchViewModel.self) private var notch
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionBar(title: "Reminders",
                       detail: calendar.reminders.isEmpty ? nil : "\(calendar.reminders.filter { !$0.done }.count)")
            if calendar.remindersAuthorized {
                if calendar.reminders.isEmpty {
                    Text("All done for today").font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(calendar.reminders) { r in
                                Button { calendar.toggle(r) } label: {
                                    HStack(spacing: Tokens.Spacing.s) {
                                        Image(systemName: r.done ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(r.done ? Tokens.Color.accentGreen : r.color)
                                        Text(r.title).font(Tokens.Typography.body).lineLimit(1)
                                            .foregroundStyle(r.done ? Tokens.Color.textTertiary : Tokens.Color.text)
                                            .strikethrough(r.done)
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PressScaleStyle())
                                .accessibilityLabel(r.title)
                                .accessibilityAddTraits(r.done ? .isSelected : [])
                            }
                        }
                    }
                }
                TextField("+ Add reminder", text: $draft)
                    .textFieldStyle(.plain).font(Tokens.Typography.caption)
                    .padding(.horizontal, Tokens.Spacing.s).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.06)))
                    .focused($focused)
                    .onSubmit { calendar.addReminder(draft); draft = "" }
            } else {
                Button("Show my reminders") { calendar.requestRemindersAccess() }
                    .buttonStyle(.borderless).foregroundStyle(Tokens.Color.accentBlue)
                Spacer(minLength: 0)
            }
        }
        .padding(Tokens.Open.cardPadding)
        .glassCard()
        .onChange(of: focused) { _, f in notch.hold(f) }
        .onDisappear { if focused { notch.hold(false) } }
    }
}

// MARK: - Shelf summary (alternative right card)

private struct ShelfSummaryCard: View {
    let shelf: ShelfStore
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionBar(title: "Shelf",
                       detail: shelf.items.isEmpty ? nil : "\(shelf.items.count) · \(shelf.totalBytes.formattedBytes)")
            if shelf.items.isEmpty {
                Text("Drop files on the notch to keep them here")
                    .font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                HStack(spacing: -10) {
                    ForEach(shelf.items.suffix(4)) { item in
                        Group {
                            if let t = item.thumbnail { Image(nsImage: t).resizable().aspectRatio(contentMode: .fill) }
                            else { Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable() }
                        }
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.4), radius: 3)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: Tokens.Spacing.s) {
                    Button("Compress all") { env.actions.run(.compress, on: shelf.items.map(\.url), options: .init()) }
                    Button("AirDrop") { shelf.airDrop(shelf.items.map(\.url)) }
                }
                .buttonStyle(.borderless).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.text)
            }
        }
        .padding(Tokens.Open.cardPadding)
        .glassCard()
    }
}
