import SwiftUI

// MARK: B1. Add a date

struct AddBirthdayView: View {
    @EnvironmentObject var model: AppModel
    @State private var text: String
    /// A half-typed line kept across a quit (Graham, Dec 17, 2026), cleared after Save or close. On this iPhone only.
    @AppStorage("draft.addSomeone") private var draft = ""

    init(initialText: String = "") {
        _text = State(initialValue: initialText)
    }
    @State private var showHint = false
    /// Set when this opened for a contact whose card has no birthday.
    @State private var missingFrom: (name: String, id: String)?
    /// After dating a picked contact with no birthday: offer to add it to their card too (Graham, Nov 22, 2026).
    @State private var writeBack: (person: Person, contactID: String, parsed: ParsedBirthday)?
    @State private var writing = false
    @State private var choices: [ContactInfo] = []
    @State private var pendingChange: (person: Person, parsed: ParsedBirthday)?
    @State private var whichOne: ParsedBirthday?
    /// The typed name is someone already here who has no birthday yet: open them, or add another (Fable N1).
    @State private var alreadyHere: (person: Person, parsed: ParsedBirthday)?
    /// A new person and the date typed for them, waiting on what the date is for.
    @State private var firstDate: (parsed: ParsedBirthday, contact: ContactInfo?)?
    /// The person saved when Save was tapped, with the date as a birthday until the next question says otherwise.
    /// Saved first so closing the app on "What is March 3 for Quinn?" can't lose them (lifecycle walk, Dec 17, 2026).
    @State private var saved: Person?
    /// Lets the typed "birthday" or "anniversary" save through once: a second tap while it runs adds nobody.
    @State private var saveGate = OnceGate()
    /// The person just added, waiting on who they are to the user (one tap, or Skip for now).
    @State private var whoFor: Person?
    @State private var askPhotosFor: Person?
    /// "Something else" chosen as the first date: its name, asked next.
    @State private var namingEvent = false
    @State private var eventName = ""

    private var parsed: ParsedBirthday? {
        guard var p = BirthdayParser.parse(text) else { return nil }
        p.name = NameCleanup.strip(p.name)
        return p
    }

    var body: some View {
        if let offer = writeBack {
            writeBackView(offer.person, offer.contactID, offer.parsed)
        } else if let person = askPhotosFor {
            BirthdayPhotosAsk(person: person) { close() }
        } else if let person = whoFor {
            RelationshipPicker(person: person, showsBack: false) {
                // Then: look for their birthday photos, or not (Nov 22, 2026).
                if person.birthday != nil && BirthdaySuggestions.looks(for: person.id) == nil { askPhotosFor = person; whoFor = nil }
                else { close() }
            }
        } else if let change = pendingChange {
            confirmChange(change.person, change.parsed)
        } else if let first = firstDate, namingEvent {
            nameEvent(first.parsed, contact: first.contact)
        } else if let first = firstDate {
            whatFor(first.parsed, contact: first.contact)
        } else if let p = whichOne {
            whichView(p)
        } else if let here = alreadyHere {
            alreadyHereView(here.person, here.parsed)
        } else {
            entry
        }
    }

    private var entry: some View {
        FlowScreen(onClose: close) {
            if let missing = missingFrom?.name {
                // Say plainly what happened, so this doesn't look like a form out of nowhere (Graham, Nov 22, 2026).
                Question(title: "\(missing)'s contact has no birthday",
                         subtitle: "Type it after the name to add \(missing) to Held Dear, or close to skip."
                            + (model.contactsToDate.isEmpty ? "" : " \(model.contactsToDate.count) more after this."),
                         style: .title)
            } else {
                Question(title: "Add someone", subtitle: "Type their name and a date to remember.", style: .display)
            }
            LineField(label: "Name and date", text: $text, placeholder: "Mike, March 3", onSubmit: save)
            if showHint {
                Text("Try: Mike, March 3").textStyle(.caption, color: Brand.inkMuted).padding(.top, -12)
            }
            if let p = parsed { preview(p) }
        } footer: {
            PrimaryButton(title: "Save", action: save)
        }
        .onAppear {
            if let missing = model.contactWithoutBirthday {
                missingFrom = missing
                model.contactWithoutBirthday = nil
            }
            if text.isEmpty && !draft.isEmpty { text = draft }
        }
        .onChange(of: text) { _, new in
            draft = new
            showHint = false
            choices = parsed.map { ContactsService.shared.contacts(matching: $0.name) } ?? []
        }
    }

    @ViewBuilder private func preview(_ p: ParsedBirthday) -> some View {
        let date = OccasionDates.longDate(OccasionDates.date(month: p.month, day: p.day, year: 2028))
        if choices.count == 1, let c = choices.first {
            HStack(spacing: 12) {
                Face(name: c.displayName, initials: String(c.displayName.prefix(1)).uppercased(),
                     image: ContactsService.shared.thumbnail(contactID: c.id))
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.fullName).textStyle(.bodyStrong)
                    Text("From your contacts · \(date)").textStyle(.caption, color: Brand.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CheckBadge()
            }
            .padding(.vertical, 12).padding(.horizontal, 16)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: Brand.radiusMd, style: .continuous))
        } else if choices.isEmpty {
            ContextLine(text: "New person: \(p.name), \(date)")
        }
    }

    private func save() {
        // Fable, PR #170: after a typed "birthday" or "anniversary" save, a second tap does nothing; the follow-up
        // questions still show.
        guard saveGate.isOpen else { return }
        guard let p = parsed else { showHint = true; return }
        if let existing = model.allPeople().first(where: { NameCleanup.isSamePerson(p.name, name: $0.name, fullName: $0.fullName) }) {
            if let b = existing.birthday, !text.lowercased().contains("anniversary") {
                if b.month == p.month && b.day == p.day { close(); return }
                pendingChange = (existing, p)
            } else {
                alreadyHere = (existing, p)
            }
            return
        }
        switch choices.count {
        case 0: chooseFirstDate(p, contact: nil)
        case 1: chooseFirstDate(p, contact: choices[0])
        default: whichOne = p
        }
    }

    private func alreadyHereView(_ person: Person, _ p: ParsedBirthday) -> some View {
        let name = DisplayName.plain(person.name)
        return FlowScreen(onClose: { alreadyHere = nil }) {
            Question(title: "Already have \(name)", subtitle: "Open \(name)'s page to add this date there, or add another \(name).")
            VStack(spacing: 0) {
                OptionRow(title: "Open \(name)'s page", caption: nil) {
                    let id = person.id
                    close()
                    model.push(.person(id, focus: nil))
                }
                OptionRow(title: "Add another \(name)", caption: nil) {
                    alreadyHere = nil
                    switch choices.count {
                    case 0: chooseFirstDate(p, contact: nil)
                    case 1: chooseFirstDate(p, contact: choices[0])
                    default: whichOne = p
                    }
                }
            }
        }
    }

    private func whichView(_ p: ParsedBirthday) -> some View {
        FlowScreen(onClose: { whichOne = nil }) {
            Question(title: "Which \(p.name)?")
            VStack(spacing: Brand.space2) {
                ForEach(choices) { c in
                    OptionRow(title: c.fullName, caption: c.month.map { m in OccasionDates.longDate(OccasionDates.date(month: m, day: c.day ?? 1, year: 2028)) },
                              action: {
                                  whichOne = nil
                                  chooseFirstDate(p, contact: c)
                              },
                              leading: { Face(name: c.displayName, initials: String(c.displayName.prefix(1)).uppercased(),
                                              image: ContactsService.shared.thumbnail(contactID: c.id)) },
                              trailing: { ChevronDisc() })
                }
            }
        }
    }

    private func confirmChange(_ person: Person, _ p: ParsedBirthday) -> some View {
        let old = person.birthday.map { OccasionDates.longDate(OccasionDates.date(month: $0.month, day: $0.day, year: 2028)) } ?? ""
        let new = OccasionDates.longDate(OccasionDates.date(month: p.month, day: p.day, year: 2028))
        return FlowScreen(onClose: { pendingChange = nil }) {
            Spacer(minLength: 60)
            Question(title: "Change \(person.name)'s birthday from \(old) to \(new)?")
        } footer: {
            PrimaryButton(title: "Yes, change it") {
                model.setBirthday(person, month: p.month, day: p.day, year: p.year)
                close()
            }
            TextLink(title: "No, keep \(old)") { pendingChange = nil }
        }
    }

    /// The person is what's added; the date is whatever it's for. Typing "birthday" or "anniversary" answers it.
    private func chooseFirstDate(_ p: ParsedBirthday, contact: ContactInfo?) {
        let lower = text.lowercased()
        if lower.contains("birthday") || lower.contains("anniversary") {
            guard saveGate.pass() else { return }
            addFirst(lower.contains("birthday") ? .birthday : .anniversary, p, contact: contact)
        }
        else {
            // Save the person now, with the date as a birthday, so nothing typed is lost if the app closes on the
            // next question. Someone already here (same contact) is left as they are: there is nothing to lose.
            // A second tap on Save while the first is held saves nothing more (Fable, PR #168).
            draft = ""   // Saved: the line is no longer half-typed.
            if saved == nil {
                saved = model.saveTypedPerson(name: p.name, fullName: contact?.fullName, contactID: contact?.id ?? pickedID(p),
                                              month: p.month, day: p.day, year: p.year ?? contact?.year)
            }
            firstDate = (p, contact)
        }
    }

    /// A picked contact keeps its link even without Contacts permission (the picker gave its ID).
    private func pickedID(_ p: ParsedBirthday) -> String? {
        missingFrom.flatMap { m in p.name.lowercased() == m.name.lowercased() ? m.id : nil }
    }

    private func nameEvent(_ p: ParsedBirthday, contact: ContactInfo?) -> some View {
        let trimmed = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
        return FlowScreen(onClose: { namingEvent = false }) {
            Question(title: "What's the day?", subtitle: "A name is enough, like Ballet recital.")
            LineField(label: "What is it?", text: $eventName, placeholder: "Ballet recital")
        } footer: {
            PrimaryButton(title: "Next") { addFirst(.event, p, contact: contact, eventName: trimmed) }
                .disabled(trimmed.isEmpty)
                .opacity(trimmed.isEmpty ? 0.45 : 1)
        }
    }

    private func addFirst(_ type: OccasionType, _ p: ParsedBirthday, contact: ContactInfo?, eventName: String? = nil) {
        namingEvent = false
        draft = ""   // Saved: the line is no longer half-typed.
        let picked = pickedID(p)
        let person: Person
        if let already = saved {
            // Saved on Save as a birthday: only the kind of day can change now.
            model.finishTypedPerson(already, as: type, year: p.year, eventName: eventName)
            person = already
            saved = nil
        } else {
            person = model.addPerson(name: p.name, fullName: contact?.fullName, contactID: contact?.id ?? picked, firstDate: type,
                                     month: p.month, day: p.day, year: type == .birthday ? (p.year ?? contact?.year) : p.year,
                                     eventName: eventName)
        }
        firstDate = nil
        if type == .birthday, let id = contact?.id ?? picked, ContactWriteBack.lacksBirthday(contactID: id) {
            writeBack = (person, id, p)
        } else {
            finish(person)
        }
    }

    private func finish(_ person: Person) {
        writeBack = nil
        if person.relationship == nil { whoFor = person }
        else if person.birthday != nil && BirthdaySuggestions.looks(for: person.id) == nil { askPhotosFor = person }
        else { close() }
    }

    private func writeBackView(_ person: Person, _ contactID: String, _ p: ParsedBirthday) -> some View {
        let date = OccasionDates.longDate(OccasionDates.date(month: p.month, day: p.day, year: 2028))
        return FlowScreen(onClose: { finish(person) }) {
            Question(title: "Add \(date) to \(p.name)'s contact too?",
                     subtitle: "Then it's in Contacts and on your other devices. Held Dear changes only the birthday, and only when you tap Add.",
                     style: .title)
        } footer: {
            VStack(spacing: Brand.space2) {
                PrimaryButton(title: writing ? "Adding…" : "Add to Contacts") {
                    guard !writing else { return }
                    writing = true
                    Task {
                        _ = await ContactWriteBack.addBirthday(contactID: contactID, month: p.month, day: p.day, year: p.year)
                        writing = false
                        finish(person)
                    }
                }
                TextLink(title: "Not now") { finish(person) }
            }
        }
    }

    private func whatFor(_ p: ParsedBirthday, contact: ContactInfo?) -> some View {
        let date = OccasionDates.longDate(OccasionDates.date(month: p.month, day: p.day, year: 2028))
        let types = OccasionOffer.firstDate
        // X goes back to the name field to fix a typo, and the person saved a moment ago goes with it (Fable, PR #168).
        // Only a closed app keeps them, with the date as a birthday.
        return FlowScreen(onClose: {
            if let person = saved { model.discardTypedPerson(person); saved = nil }
            firstDate = nil
        }) {
            Question(title: "What is \(date) for \(p.name)?", subtitle: "You can add more dates on \(p.name)'s page.")
            VStack(spacing: 0) {
                ForEach(types, id: \.self) { t in
                    OptionRow(title: t == .event ? "Something else" : t.label,
                              caption: t == .event ? "A recital, a retirement, a new home" : nil) {
                        if t == .event { eventName = ""; namingEvent = true } else { addFirst(t, p, contact: contact) }
                    }
                }
            }
        }
    }

    private func close() { draft = ""; model.route = nil }
}

// MARK: B1b. Ask again (Graham, Dec 17, 2026)

/// Shown once on a person's page when the app closed before "What is March 3 for Quinn?" was answered. The person was
/// kept with the date as a birthday; the answer swaps it for the right kind of day. Wording approved Dec 17, 2026.
struct FirstDateAgain: View {
    @EnvironmentObject var model: AppModel
    let person: Person
    var onDone: () -> Void
    @State private var namingEvent = false
    @State private var eventName = ""

    var body: some View {
        let date = person.birthday.map { OccasionDates.longDate(OccasionDates.date(month: $0.month, day: $0.day, year: 2028)) } ?? ""
        if namingEvent {
            let trimmed = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
            FlowScreen(onClose: { namingEvent = false }) {
                Question(title: "What's the day?", subtitle: "A name is enough, like Ballet recital.")
                LineField(label: "What is it?", text: $eventName, placeholder: "Ballet recital")
            } footer: {
                PrimaryButton(title: "Next") { answer(.event, name: trimmed) }
                    .disabled(trimmed.isEmpty)
                    .opacity(trimmed.isEmpty ? 0.45 : 1)
            }
        } else {
            FlowScreen(onClose: onDone) {
                Question(title: "Is \(date) \(person.name)'s birthday?", subtitle: "You added it without saying what it was.")
                VStack(spacing: 0) {
                    ForEach(OccasionOffer.firstDate, id: \.self) { t in
                        OptionRow(title: t == .event ? "Something else" : t.label,
                                  caption: t == .event ? "A recital, a retirement, a new home" : nil) {
                            if t == .event { eventName = ""; namingEvent = true } else { answer(t) }
                        }
                    }
                }
            }
        }
    }

    private func answer(_ type: OccasionType, name: String? = nil) {
        model.finishTypedPerson(person, as: type, year: person.birthday?.birthYear, eventName: name)
        onDone()
    }
}

// MARK: B2. Save an idea (typed or spoken)

struct AddWishView: View {
    @EnvironmentObject var model: AppModel
    var preselected: Person?
    @State private var text = ""
    @State private var chosen: Person?
    @State private var askWho = false
    /// A half-typed idea kept across a quit (Graham, Dec 17, 2026), cleared after Save or close. On this iPhone only.
    @AppStorage("draft.saveIdea") private var draft = ""
    /// Whose idea the draft was: an idea typed on Ana's page doesn't reappear on Ben's.
    @AppStorage("draft.saveIdea.for") private var draftFor = ""
    private var draftKey: String { preselected?.id.uuidString ?? "anyone" }

    var body: some View {
        if askWho {
            WhoIsThisFor(people: model.allPeople(), preview: text) { person in
                save(to: person, text: WishParser.parse(text, names: [person.name]).text)
            } onClose: { askWho = false }
        } else {
            FlowScreen(onClose: { clearDraft(); model.route = nil }) {
                Question(title: preselected.map { "What would \($0.name) love?" } ?? "Save an idea",
                         subtitle: preselected == nil ? "Type it, like \"Ada: blue skates\"." : "One line is plenty.")
                LineField(label: "The idea", text: $text, placeholder: preselected == nil ? "Ada: blue skates" : "Blue gardening gloves",
                          onSubmit: submit)
                if let person = matched {
                    HStack(spacing: 12) {
                        Face(person: person)
                        Text("For \(person.name)").textStyle(.bodyStrong).frame(maxWidth: .infinity, alignment: .leading)
                        CheckBadge()
                    }
                    .padding(.vertical, 12).padding(.horizontal, 16)
                    .background(Brand.card, in: RoundedRectangle(cornerRadius: Brand.radiusMd, style: .continuous))
                }
            } footer: {
                PrimaryButton(title: "Save", action: submit)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .onAppear { if text.isEmpty && draftFor == draftKey { text = draft } }
            .onChange(of: text) { _, new in draft = new; draftFor = draftKey }
        }
    }

    private func clearDraft() { draft = ""; draftFor = "" }

    private var matched: Person? {
        if let preselected { return preselected }
        let people = model.allPeople()
        guard let i = WishParser.parse(text, names: people.map(\.name)).index else { return nil }
        return people[i]
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if let preselected { save(to: preselected, text: trimmed); return }
        let people = model.allPeople()
        let result = WishParser.parse(trimmed, names: people.map(\.name))
        if let i = result.index { save(to: people[i], text: result.text) } else { askWho = true }
    }

    private func save(to person: Person, text: String) {
        model.addWish(to: person, text: text)
        clearDraft()
        model.route = nil
    }
}

/// "Who is this for?": inner ring first, then everyone.
struct WhoIsThisFor: View {
    var people: [Person]
    var preview: String
    var onPick: (Person) -> Void
    var onClose: () -> Void
    @State private var search = ""

    var body: some View {
        FlowScreen(onClose: onClose) {
            Question(title: "Who is this for?", subtitle: preview)
            if people.count > 12 {
                TextField("Search", text: $search).textStyle(.body)
                    .padding(.horizontal, Brand.space4).frame(minHeight: 48)
                    .background(Brand.card, in: RoundedRectangle(cornerRadius: Brand.radiusSm, style: .continuous))
            }
            VStack(spacing: Brand.space2) {
                ForEach(sorted, id: \.id) { p in
                    OptionRow(title: p.name, caption: p.ring == .inner ? "Inner ring" : nil, action: { onPick(p) },
                              leading: { Face(person: p) }, trailing: { ChevronDisc() })
                }
            }
        }
    }

    private var sorted: [Person] {
        let list = search.isEmpty ? people : people.filter { $0.name.localizedCaseInsensitiveContains(search) }
        return list.sorted { a, b in
            if (a.ring == .inner) != (b.ring == .inner) { return a.ring == .inner }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}
