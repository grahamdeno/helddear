import Contacts
import Foundation
import SwiftUI
import UIKit
import WidgetKit

/// Where a Moment's flow opens.
enum MomentStep: Equatable {
    /// Pick from the Moment's state (Home row taps).
    case auto
    case wishPrompt      // B3
    case choose          // C2
    case nextStep        // C3
    case mailCard        // Mail a real card (Handwrytten)
    case dayOf           // D1 opened in the app: call or message
    case photo           // D2
    case confirmCall     // E1, "Did you reach Mom?"
    case record          // E1
    case missed          // F1
}

enum Route: Identifiable, Equatable {
    case moment(UUID, MomentStep)
    case season(Date)
    case person(UUID)
    case addBirthday(String)
    case addWish(UUID?)
    case rings
    case settings
    case lifetime
    case ideas(UUID)
    /// The occasion plan for a Moment (its id).
    case plan(UUID)
    /// A shared holiday's page: the occasion type's raw value and the year.
    case holiday(String, Int)

    var id: String {
        switch self {
        case .moment(let id, _): "moment-\(id)"
        case .season(let d): "season-\(d.timeIntervalSince1970)"
        case .person(let id): "person-\(id)"
        case .addBirthday: "add-birthday"
        case .addWish(let id): "add-wish-\(id?.uuidString ?? "")"
        case .rings: "rings"
        case .settings: "settings"
        case .lifetime: "lifetime"
        case .ideas(let id): "ideas-\(id)"
        case .plan(let id): "plan-\(id)"
        case .holiday(let type, let year): "holiday-\(type)-\(year)"
        }
    }
}

/// A page pushed from Home (version B, approved Nov 20, 2026). Home is the only root; every other page slides in
/// with a back link that names where you came from.
enum Nav: Hashable {
    /// A person's page; `focus` is the occasion (a Moment's id) to show first.
    case person(UUID, focus: UUID?)
    /// A shared holiday's page: the occasion type's raw value and the year.
    case holiday(String, Int)
    case people
    case ideas
    /// One item in a plan (an Act's id).
    case item(UUID)
    /// "Who is Ben to you?" for a person.
    case relationship(UUID)
    /// Everything else about a person, one page in from their page.
    case personDetails(UUID)
    /// One part of a person's page on its own (Graham, Nov 22, 2026): what they love, saved ideas, or photos.
    case personPart(UUID, PersonPart)
}

/// The parts of a person's page that open from a tile, one at a time.
enum PersonPart: String, Hashable { case loves, ideas, photos }

@MainActor
final class AppModel: ObservableObject {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    /// What happened when the saved store was opened at launch. A screen shows one calm line for each failure case
    /// (worded later): `.freshStoreOldKeptAside` (old file kept on this phone, new plans are saved) and
    /// `.inMemoryThisLaunch` (nothing added this launch is saved).
    let storeOutcome: OpenedStore.Outcome
    var couldNotOpenSavedPlans: Bool { storeOutcome != .opened }
    var runningInMemoryThisLaunch: Bool { storeOutcome == .inMemoryThisLaunch }
    /// Where the old store was kept, if it could be moved aside.
    let keptStoreURL: URL?
    /// The "couldn't be opened" screen was answered (Continue) this launch.
    @Published var setAsideAcknowledged = false

    @Published var route: Route?
    /// Picked contacts still waiting for a date, shown one after another after Add a birthday closes.
    /// Contacts picked without a birthday, still to date: name and contact ID.
    var contactsToDate: [(name: String, id: String)] = []
    /// A person whose "What do they love?" editor should open when their page appears (from the six-week alert).
    var openLovesFor: UUID?
    /// A "Get the family in" alert was tapped: the person's page opens the who-to-ask flow for this day.
    var openFamilyFor: UUID?
    /// People just added from Contacts, still to be asked who they are to the user (Nov 22, 2026).
    @Published var relationshipQueue: [UUID] = []
    /// "4 added." shown on the first of those questions instead of an alert.
    var importSummary: String?
    /// The contact just picked had no birthday on their card, so Add someone says so (Graham, Nov 22, 2026).
    var contactWithoutBirthday: (name: String, id: String)?

    /// Brings a contact card's other dates in as days (Lifetime, like Add a day). Returns how many were added.
    @discardableResult
    func addContactDates(_ dates: [ContactDate], partner: String?, to person: Person) -> Int {
        guard Purchases.shared.hasLifetime else { return 0 }
        let offers = ContactDates.offers(dates, existing: person.occasions.map { ($0.type, $0.month, $0.day) })
        for d in offers {
            if d.isAnniversary {
                addOccasion(person, type: .anniversary, month: d.month, day: d.day, year: d.year, partnerName: partner)
            } else {
                addOccasion(person, type: .event, month: d.month, day: d.day, year: d.year, partnerName: ContactDates.title(d))
            }
        }
        return offers.count
    }
    /// Pages pushed from Home, oldest first.
    @Published var navPath: [Nav] = []
    @Published var onboarded: Bool { didSet { defaults.set(onboarded, forKey: "onboarded") } }
    @Published var firstVisitCardDismissed: Bool { didSet { defaults.set(firstVisitCardDismissed, forKey: "firstVisitCardDismissed") } }
    @Published var notificationsAllowed = true
    /// Bumped after any change so lists that read the store directly redraw.
    @Published var revision = 0
    /// Ideas whose link preview was asked for this launch, so a page is asked once.
    private var previewsAsked: Set<UUID> = []

    /// The Moment whose call the app just started.
    private var callMomentID: UUID?
    private let defaults = UserDefaults.standard
    /// The running model, for the background refresh task.
    static weak var current: AppModel?

    init(inMemory: Bool = false) {
        let opened = Store.open(inMemory: inMemory)
        container = opened.container
        storeOutcome = opened.outcome
        keptStoreURL = opened.keptStoreURL
        onboarded = UserDefaults.standard.bool(forKey: "onboarded")
        firstVisitCardDismissed = UserDefaults.standard.bool(forKey: "firstVisitCardDismissed")

        NotificationService.shared.configure()
        NotificationService.shared.onOpen = { [weak self] kind, moment, month, action in
            self?.handleNotification(kind: kind, momentID: moment, monthStart: month, action: action)
        }
        CallService.shared.onConnected = { [weak self] in self?.callConnected() }
        AppModel.current = self
        if !inMemory { ICloudSync.start(container) { [weak self] in self?.revision += 1 } }
        _ = Purchases.shared
        NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.onboarded else { return }
                self.syncContacts()
                self.writeSnapshots()
                await self.scheduleAlerts()
                self.revision += 1
            }
        }
    }

    // MARK: Refresh

    /// Runs on launch and whenever the app becomes active.
    func refresh(now: Date = Date()) async {
        importInbox()
        if onboarded { syncContacts() }
        MomentEngine.refresh(context, now: now)
        syncPartnerNames()
        applyTraditions(now: now)
        checkReturnFromCall()
        writeSnapshots(now: now)
        syncLiveDays(now: now)
        let status = await NotificationService.shared.authorizationStatus()
        notificationsAllowed = status == .authorized || status == .provisional || status == .ephemeral
        await scheduleAlerts(now: now)
        revision += 1
    }

    /// The Lock Screen cards: today's days and soon arrivals (Graham, Nov 22, 2026).
    func syncLiveDays(now: Date = Date()) {
        let today = Calendar.current.startOfDay(for: now)
        let moments = allMoments().filter { $0.person != nil && $0.dueDate >= today }
        var days: [LiveDays.Day] = [], arrivals: [LiveDays.Arrival] = []
        var lines: [UUID: (line: String, ready: Int, total: Int)] = [:], initials: [UUID: String] = [:]
        for m in moments {
            guard let person = m.person else { continue }
            let name = DisplayName.plain(person.name)
            if Calendar.current.isDate(m.dueDate, inSameDayAs: now) {
                days.append(LiveDays.Day(id: m.id, title: m.type.subject(name: name, partner: m.occasion?.partnerName).capitalizedFirst,
                                         dueDate: m.dueDate, ring: m.occasion?.effectiveRing ?? .outer,
                                         settled: m.status.isSettled, personal: m.type.kind != .holiday))
                let total = m.planParts.count, ready = m.planParts.filter(\.isReady).count
                let line = m.type == .birthday && m.turning != nil ? "Turning \(m.turning!) today"
                    : (total > 0 ? "\(ready) of \(total) ready" : "Today")
                lines[m.id] = (line, ready, total)
                initials[m.id] = person.initials
            }
            for act in m.planParts {
                guard let arrives = act.arrivesBy, Orders.applies(PartSteps.family(forKindRaw: act.kindRaw)) else { continue }
                let item = PartSteps.displayName(kindRaw: act.kindRaw, label: act.label, title: act.title)
                arrivals.append(LiveDays.Arrival(id: act.id, title: "\(name)'s \(item.lowercased())", arrives: arrives,
                                                 placed: Orders.isPlaced(act.currentStep ?? "open"), ready: act.isReady))
                initials[act.id] = person.initials
            }
        }
        let initialsOnly = UserDefaults(suiteName: AppGroup.identifier)?.bool(forKey: "lockScreenInitialsOnly") ?? false
        LiveDayService.sync(days: days, arrivals: arrivals, lines: lines, initialsOnly: initialsOnly, initials: initials, now: now)
    }

    func save() {
        try? context.save()
        revision += 1
    }

    /// Save, then bring alerts, the widget and the share-sheet people list up to date.
    func commit() {
        save()
        writeSnapshots()
        Task { await scheduleAlerts() }
    }

    func scheduleAlerts(now: Date = Date()) async {
        let moments = allMoments().filter { $0.person != nil && $0.dueDate >= Calendar.current.startOfDay(for: now).addingTimeInterval(-5 * 86400) }
        let states = moments.map(state(for:))
        let seasons = AlertPlanner.seasons(from: states, now: now)
        let result = AlertPlanner.plan(moments: states, seasons: seasons, now: now)
        for (id, date) in result.headsUpUpdates {
            moments.first { $0.id == id }?.headsUpAt = date
        }
        try? context.save()
        // Alerts the user turned off one at a time stay off (Nov 22, 2026).
        let off = CancelledAlerts.all()
        await NotificationService.shared.replace(with: result.alerts.filter { !off.contains($0.id) })
    }

    func state(for m: Moment) -> MomentState {
        let person = m.person
        let plan = m.plan
        let isPlanMoment = m.isPlanMoment
        return MomentState(id: m.id, personName: person?.name ?? "Someone", ring: m.occasion?.effectiveRing ?? .outer,
                           dueDate: m.dueDate, status: m.status, planKind: plan?.kind, planTitle: plan?.label ?? plan?.title,
                           planDone: plan?.isDone ?? false,
                           greetingDone: m.greetingSent,
                           anyActDone: m.anyActDone, openWishCount: person?.openWishes.count ?? 0,
                           hasPhone: phone(for: person) != nil, turning: m.turning, headsUpAt: m.headsUpAt,
                           occasion: m.type, partnerName: m.occasion?.partnerName,
                           partsReady: isPlanMoment ? m.partsReady : 0,
                           partsTotal: isPlanMoment ? m.planParts.count : 0,
                           isPlanMoment: isPlanMoment,
                           lovesKnown: !(person?.loves.isEmpty ?? false),
                           familyOn: familyOn(for: m),
                           familyHandled: FamilyCircle.shared.record(for: m.id).handled,
                           familyCardAsked: FamilyCircle.shared.record(for: m.id).choice == .card,
                           familyFollowedUp: FamilyCircle.shared.record(for: m.id).followedUp)
    }

    /// Whether "Get the family in" applies to this day: a personal day, and the person's switch (inner circle by default).
    func familyOn(for m: Moment) -> Bool {
        guard let person = m.person, FamilyIn.applies(to: m.type) else { return false }
        return FamilyIn.isOn(ring: m.occasion?.effectiveRing ?? .outer, override: FamilyCircle.shared.override(for: person.id))
    }

    func seasons(now: Date = Date()) -> [Season] {
        AlertPlanner.seasons(from: allMoments().filter { $0.person != nil }.map(state(for:)), now: now)
    }

    // MARK: Lookups

    func allPeople() -> [Person] {
        ((try? context.fetch(FetchDescriptor<Person>())) ?? []).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func allMoments() -> [Moment] { (try? context.fetch(FetchDescriptor<Moment>())) ?? [] }

    // MARK: Pages pushed from Home

    /// The page a route opens when it's a page rather than a flow: people, holidays and plans slide in from Home.
    func navTarget(for route: Route) -> Nav? {
        switch route {
        case .person(let id): return .person(id, focus: nil)
        case .plan(let id): return moment(id)?.person.map { .person($0.id, focus: id) }
        case .holiday(let raw, let year): return .holiday(raw, year)
        case .rings: return .people
        default: return nil
        }
    }

    func push(_ nav: Nav) {
        guard navPath.last != nav else { return }
        navPath.append(nav)
    }

    /// The back link's words on a pushed page: the page before it, or Home.
    func backTitle(for nav: Nav) -> String {
        guard let i = navPath.firstIndex(of: nav), i > 0 else { return "Home" }
        return title(of: navPath[i - 1])
    }

    func title(of nav: Nav) -> String {
        switch nav {
        case .person(let id, _): return person(id).map { DisplayName.plain($0.name) } ?? "Back"
        case .holiday(let raw, _): return HolidayRef(raw: raw)?.label ?? "Back"
        case .people: return "Everyone"
        case .ideas: return "Ideas"
        case .relationship: return "Who they are"
        case .personDetails(let id): return person(id).map { "\(DisplayName.plain($0.name))'s details" } ?? "Back"
        case .personPart(let id, let part):
            let name = person(id).map { DisplayName.plain($0.name) } ?? "Back"
            switch part {
            case .loves: return "What \(name) loves"
            case .ideas: return "Ideas for \(name)"
            case .photos: return "\(name)'s photos"
            }
        case .item(let id): return act(id).map { PartSteps.displayName(kindRaw: $0.kindRaw, label: $0.label, title: $0.title) } ?? "Back"
        }
    }

    func act(_ id: UUID) -> Act? { allMoments().flatMap(\.acts).first { $0.id == id } }

    /// Who an item can be from: the household (a partner and the children) first, then anyone else in the inner
    /// ring, other than the person it's for. The item page shows the household and puts the rest under "Someone
    /// else" (feedback on build 1017).
    func household(for person: Person?) -> [Person] {
        let people = allPeople().filter { $0.id != person?.id }
        let core = people.filter { [.partner, .child].contains(Relationship.group($0.relationship)) }
        let inner = people.filter { $0.ring == .inner && !core.contains($0) }
        return core + inner
    }

    func moment(_ id: UUID) -> Moment? { allMoments().first { $0.id == id } }
    func person(_ id: UUID) -> Person? { allPeople().first { $0.id == id } }

    /// The other half of an anniversary, for the two-photo circles (nil when there's nothing to pair).
    func pairPartner(for moment: Moment) -> PairSide? {
        guard let occasion = moment.occasion, let owner = moment.person else { return nil }
        if occasion.type == .anniversary, let linked = linkedPartner(of: occasion), linked.id != owner.id { return .person(linked.id) }
        return AnniversaryPair.partner(type: occasion.type, partnerName: occasion.partnerName,
                                       extraRecipientIDs: occasion.extraRecipientIDs, ownerID: owner.id,
                                       people: allPeople().map { .init(id: $0.id, name: $0.name, fullName: $0.fullName) },
                                       yourName: UserDefaults.standard.string(forKey: "yourName") ?? "")
    }

    /// "Ana & Marco" for an anniversary with a known other half; nil otherwise.
    func pairName(for moment: Moment) -> String? {
        guard let owner = moment.person, let side = pairPartner(for: moment) else { return nil }
        let other: String
        switch side {
        case .person(let id): other = DisplayName.plain(person(id)?.name ?? "")
        case .you: other = DisplayName.plain(UserDefaults.standard.string(forKey: "yourName") ?? "")
        case .initials(let typed): other = DisplayName.plain(typed)
        }
        guard !other.isEmpty else { return nil }
        return "\(DisplayName.plain(owner.name)) & \(other)"
    }

    /// The user's own anniversary, wherever it's kept (on the partner's page).
    func yourAnniversary() -> Occasion? {
        let you = (UserDefaults.standard.string(forKey: "yourName") ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        for p in allPeople() {
            for o in p.occasions where o.type == .anniversary {
                let typed = (o.partnerName ?? "").trimmingCharacters(in: .whitespaces).lowercased()
                if typed == "you" || (!you.isEmpty && typed == you) { return o }
            }
        }
        return nil
    }

    /// A banner for an anniversary: the couple's photo when one is set, else both faces side by side.
    func anniversaryBanner(for moment: Moment, aspect: CGFloat) async -> UIImage? {
        if let file = OccasionPhotos.file(for: moment.occasion?.id), let image = PhotoStore.load(file) {
            return await FaceFinder.shared.banner(of: image, aspect: aspect)
        }
        guard let owner = moment.person, let side = pairPartner(for: moment) else { return nil }
        let halfAspect = aspect / 2
        let left = await FaceFinder.shared.banner(for: owner, aspect: halfAspect)
        var right: UIImage?
        switch side {
        case .person(let id): right = await FaceFinder.shared.banner(for: person(id), aspect: halfAspect)
        case .you: if let me = PhotoStore.load(YouProfile.photoFile) { right = await FaceFinder.shared.banner(of: me, aspect: halfAspect) }
        case .initials: right = nil
        }
        guard let left else { return right }
        guard let right else { return left }
        return PairBanner.join(left, right, aspect: aspect)
    }

    /// A person's own next day (birthday, anniversary, life moment), leaving out shared holidays.
    func nextPersonalMoment(for person: Person, now: Date = Date()) -> Moment? {
        let today = Calendar.current.startOfDay(for: now)
        return person.occasions.filter { $0.type.kind != .holiday }.flatMap(\.moments)
            .filter { $0.dueDate >= today }.sorted { $0.dueDate < $1.dueDate }.first
    }

    /// Upcoming shared holidays, one each: which holiday, its date and how many people are in it.
    func upcomingHolidays(now: Date = Date()) -> [(ref: HolidayRef, year: Int, date: Date, people: Int)] {
        let today = Calendar.current.startOfDay(for: now)
        let moments = allMoments().filter { $0.type.kind == .holiday && $0.person != nil && $0.dueDate >= today }
        let groups = Dictionary(grouping: moments) { m in
            Holidays.groupKey(type: m.type, year: m.year, partner: m.occasion?.partnerName) ?? m.type.rawValue
        }
        return groups.values.compactMap { g in
            guard let f = g.first else { return nil }
            return (HolidayRef(type: f.type, name: f.occasion?.partnerName), f.year, f.dueDate, g.count)
        }.sorted { $0.date < $1.date }
    }

    /// The next open Moment for a person (their upcoming birthday).
    func nextMoment(for person: Person, now: Date = Date()) -> Moment? {
        let today = Calendar.current.startOfDay(for: now)
        return person.occasions.flatMap(\.moments).filter { $0.dueDate >= today }.sorted { $0.dueDate < $1.dueDate }.first
    }

    func phone(for person: Person?) -> String? {
        guard let person else { return nil }
        // A number typed in Held Dear wins over the contact's (Nov 21, 2026): it's there because it should be used.
        if let typed = person.manualPhone, !typed.isEmpty { return typed }
        return ContactsService.shared.phone(contactID: person.contactID)
    }

    /// Keeps the number and address from a picked contact on the person, filling only empty fields (Nov 22, 2026).
    /// Returns true when something was added.
    @discardableResult
    func keepContactDetails(_ pick: ContactImport.Pick, on person: Person) -> Bool {
        let f = pick.fills(phone: person.manualPhone, address: person.mailingAddress)
        if let p = f.phone { person.manualPhone = p }
        if let a = f.address { person.mailingAddress = a }
        return f.phone != nil || f.address != nil
    }

    func address(for person: Person?) -> String? {
        if let a = ContactsService.shared.address(contactID: person?.contactID) { return a }
        return person?.mailingAddress?.oneLine
    }

    /// The person's ZIP code, from Contacts or the address kept in the app (story 2.14).
    func zip(for person: Person?) -> String? {
        if let a = ContactsService.shared.mailAddress(contactID: person?.contactID), let z = Places.zip(in: a.zip) { return z }
        return Places.zip(in: person?.mailingAddress?.zip)
    }

    /// The photo set for cards: last year's record photo, every photo saved to the person (top one first), then the contact photo.
    func photoChoices(for person: Person) -> [PhotoChoice] {
        var choices: [PhotoChoice] = []
        if let entry = person.sortedLedger.first(where: { $0.photoFile != nil }), let file = entry.photoFile,
           let image = PhotoStore.load(file) {
            choices.append(PhotoChoice(id: "ledger-\(file)", image: image, file: file, label: "From \(entry.year)"))
        }
        for file in person.photoFiles.reversed() where !choices.contains(where: { $0.file == file }) {
            if let image = PhotoStore.load(file) {
                choices.append(PhotoChoice(id: "saved-\(file)", image: image, file: file, label: "Saved for \(person.name)"))
            }
        }
        // Every saved photo is offered (feedback on build 1021), after last year's.
        if let contact = ContactsService.shared.photo(contactID: person.contactID) {
            choices.append(PhotoChoice(id: "contact", image: contact, file: nil, label: "\(person.name)'s contact photo"))
        }
        return choices
    }

    // MARK: People and dates

    /// Adds a person with a birthday, or changes an existing person's date.
    @discardableResult
    func addPerson(name: String, fullName: String?, contactID: String?, month: Int, day: Int, year: Int?, ring: Ring = .outer) -> Person {
        let person: Person
        if let existing = allPeople().first(where: { ($0.contactID != nil && $0.contactID == contactID) }) {
            person = existing
        } else {
            person = Person(name: name, fullName: fullName, contactID: contactID, ring: ring)
            person.showAgeOnCard = true   // On by default for new people (Graham, Nov 22, 2026).
            context.insert(person)
        }
        setBirthday(person, month: month, day: day, year: year)
        return person
    }

    /// Adds a person with their first date, whatever it's for: a birthday, an anniversary or a life moment. A
    /// one-time moment typed without a year is its next one.
    @discardableResult
    func addPerson(name: String, fullName: String?, contactID: String?, firstDate type: OccasionType,
                   month: Int, day: Int, year: Int?, eventName: String? = nil) -> Person {
        if type == .birthday {
            return addPerson(name: name, fullName: fullName, contactID: contactID, month: month, day: day, year: year)
        }
        let person: Person
        if let existing = allPeople().first(where: { $0.contactID != nil && $0.contactID == contactID }) {
            person = existing
        } else {
            person = Person(name: name, fullName: fullName, contactID: contactID, ring: .outer)
            person.showAgeOnCard = true   // On by default for new people (Graham, Nov 22, 2026).
            context.insert(person)
        }
        let when = year ?? (type.kind == .once ? Calendar.current.component(.year, from: OccasionDates.nextDate(month: month, day: day, onOrAfter: Calendar.current.startOfDay(for: Date()))) : nil)
        addOccasion(person, type: type, month: month, day: day, year: when, partnerName: type == .event ? eventName : nil)
        return person
    }

    /// Add someone, step 1 (PR #168): the person typed is saved the moment Save is tapped, with the date as a birthday,
    /// so closing the app on "What is March 3 for Quinn?" can't lose them. Returns nil, and saves nothing, when someone
    /// from the same contact is already here. The screen and FirstDateTests both go through this.
    func saveTypedPerson(name: String, fullName: String?, contactID: String?, month: Int, day: Int, year: Int?) -> Person? {
        if let cid = contactID, allPeople().contains(where: { $0.contactID == cid }) { return nil }
        let person = addPerson(name: name, fullName: fullName, contactID: contactID, firstDate: .birthday, month: month,
                               day: day, year: year)
        markFirstDate(person, unanswered: true)
        return person
    }

    /// People saved on Save whose "What is March 3 for Quinn?" was never answered (the app closed first). Kept on this
    /// iPhone only, as a list of ids, so the person's page can ask once more (Graham, Dec 17, 2026; Fable, PR #168).
    private static let unansweredKey = "firstDateUnanswered"

    func firstDateUnanswered(_ person: Person) -> Bool {
        (defaults.stringArray(forKey: Self.unansweredKey) ?? []).contains(person.id.uuidString)
    }

    func markFirstDate(_ person: Person, unanswered: Bool) {
        var ids = Set(defaults.stringArray(forKey: Self.unansweredKey) ?? [])
        if unanswered { ids.insert(person.id.uuidString) } else { ids.remove(person.id.uuidString) }
        defaults.set(Array(ids), forKey: Self.unansweredKey)
    }

    /// Add someone, step 2: the question answered. A birthday keeps what was saved; any other kind of day replaces the
    /// birthday on the same month and day.
    func finishTypedPerson(_ person: Person, as type: OccasionType, year: Int?, eventName: String? = nil) {
        markFirstDate(person, unanswered: false)
        guard type != .birthday else { return }
        changeFirstDate(person, to: type, year: year, eventName: eventName)
    }

    /// Add someone, step 2 closed with X (Fable, PR #168): back to the name field to fix a typo, so the person saved a
    /// moment ago goes again. Not remembered as removed, so the same contact can be added again straight away.
    func discardTypedPerson(_ person: Person) {
        markFirstDate(person, unanswered: false)
        context.delete(person)
        commit()
    }

    /// A person saved on Save with the typed date as a birthday, when the next question says the date is another kind of
    /// day (lifecycle walk, Dec 17, 2026). Swaps that birthday for the right occasion on the same month and day. Use only
    /// for a person just added this way: their birthday, and its moment, are deleted.
    func changeFirstDate(_ person: Person, to type: OccasionType, year: Int?, eventName: String? = nil) {
        guard type != .birthday, let birthday = person.birthday else { return }
        let month = birthday.month, day = birthday.day
        let nextYear = Calendar.current.component(.year, from: OccasionDates.nextDate(month: month, day: day,
                                                                                         onOrAfter: Calendar.current.startOfDay(for: Date())))
        // A one-time day needs its coming year: a year before this one (a birth year typed with the date) would put it
        // in the past (Fable, PR #170).
        let when: Int? = type.kind == .once ? max(year ?? nextYear, nextYear) : year
        // Always in place (Fable, PR #170): the day, its moments, a plan, a greeting already sent and alerts all stay.
        birthday.typeRaw = type.rawValue
        birthday.birthYear = when
        birthday.partnerName = type == .event ? eventName : nil
        // Anything already recorded for this day's moments takes the new kind too.
        let ids = Set(birthday.moments.map(\.id))
        for entry in person.ledger where entry.momentID.map(ids.contains) == true { entry.occasionTypeRaw = type.rawValue }
        MomentEngine.refresh(context)
        commit()
    }

    /// Adds a non-birthday occasion: an anniversary, a holiday, or a one-time life moment.
    func addOccasion(_ person: Person, type: OccasionType, month: Int, day: Int, year: Int?, partnerName: String? = nil,
                     partnerID: UUID? = nil) {
        if type.kind == .holiday, person.occasions.contains(where: { $0.type == type }) { return }
        let occasion = Occasion(type: type, month: month, day: day, birthYear: year)
        occasion.partnerName = partnerName
        context.insert(occasion)
        occasion.person = person
        if type == .anniversary, let partnerID, partnerID != person.id { AnniversaryLinks.set(partnerID, for: occasion.id) }
        MomentEngine.refresh(context)
        commit()
    }

    func removeOccasion(_ occasion: Occasion) {
        guard occasion.type != .birthday else { return }
        context.delete(occasion)
        commit()
    }

    func setBirthday(_ person: Person, month: Int, day: Int, year: Int?) {
        if let b = person.birthday {
            b.month = month; b.day = day
            if let year { b.birthYear = year }
        } else {
            let occasion = Occasion(month: month, day: day, birthYear: year)
            context.insert(occasion)
            occasion.person = person
        }
        MomentEngine.refresh(context)
        commit()
    }

    func delete(_ person: Person) {
        markFirstDate(person, unanswered: false)
        if let id = person.contactID {
            // Remembered so a re-sync never brings back someone the user removed.
            var removed = Set(defaults.stringArray(forKey: "removedContactIDs") ?? [])
            removed.insert(id)
            defaults.set(Array(removed), forKey: "removedContactIDs")
        }
        for file in person.photoFiles { PhotoStore.delete(file) }
        keepLinkedAnniversaries(leaving: person)
        context.delete(person)
        commit()
    }

    // MARK: Linked anniversaries (Nov 22, 2026)

    private func linkDays() -> [AnniversaryLinks.Day] {
        allPeople().flatMap { p in
            p.occasions.filter { $0.type == .anniversary }.map { o in
                AnniversaryLinks.Day(id: o.id, ownerID: p.id, month: o.month, day: o.day, year: o.birthYear,
                                     partnerName: o.partnerName, planned: o.moments.reduce(0) { $0 + $1.acts.count })
            }
        }
    }

    private func linkPeople() -> [AnniversaryLinks.Someone] {
        allPeople().map { .init(id: $0.id, name: $0.name, fullName: $0.fullName) }
    }

    private func occasion(_ id: UUID) -> Occasion? {
        for p in allPeople() { if let o = p.occasions.first(where: { $0.id == id }) { return o } }
        return nil
    }

    /// The person an anniversary is linked to, when that person is still in the app.
    func linkedPartner(of occasion: Occasion) -> Person? {
        AnniversaryLinks.partner(of: occasion.id).flatMap { person($0) }
    }

    /// Anniversaries kept on someone else's page and linked to this person, shown on this page too.
    func sharedAnniversaries(for person: Person) -> [Occasion] {
        AnniversaryLinks.shared(with: person.id, days: linkDays(), links: AnniversaryLinks.all()).compactMap { occasion($0.id) }
    }

    /// Picks (or clears) the other half of an anniversary: a person in the app, or a typed name.
    func setPartner(_ occasion: Occasion, person partner: Person?, typed: String?) {
        if let partner, partner.id != occasion.person?.id {
            AnniversaryLinks.set(partner.id, for: occasion.id)
            occasion.partnerName = partner.name
        } else {
            AnniversaryLinks.set(nil, for: occasion.id)
            occasion.partnerName = typed?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        }
        commit()
    }

    /// Two anniversaries that look like one couple's day, offered once to combine (never without a tap).
    func combineOffer(for person: Person) -> (keep: Occasion, drop: Occasion)? {
        let offers = AnniversaryLinks.combineOffers(days: linkDays(), links: AnniversaryLinks.all(), people: linkPeople(),
                                                    skipped: { AnniversaryLinks.isSkipped($0, $1) })
        for o in offers where o.keep.ownerID == person.id || o.drop.ownerID == person.id {
            if let keep = occasion(o.keep.id), let drop = occasion(o.drop.id) { return (keep, drop) }
        }
        return nil
    }

    /// Makes two anniversaries one: plans move to the one kept, which is linked to the other person.
    func combine(keep: Occasion, drop: Occasion) {
        guard let other = drop.person, keep.id != drop.id else { return }
        for m in drop.moments {
            if let target = keep.moments.first(where: { $0.year == m.year }) {
                for act in m.acts { act.moment = target }
            } else {
                m.occasion = keep
            }
        }
        if keep.birthYear == nil { keep.birthYear = drop.birthYear }
        if OccasionPhotos.file(for: keep.id) == nil, let file = OccasionPhotos.file(for: drop.id) {
            OccasionPhotos.set(file, for: keep.id)
        }
        OccasionPhotos.set(nil, for: drop.id)
        AnniversaryLinks.set(nil, for: drop.id)
        AnniversaryLinks.set(other.id, for: keep.id)
        keep.partnerName = other.name
        context.delete(drop)
        MomentEngine.refresh(context)
        commit()
    }

    func skipCombine(_ a: Occasion, _ b: Occasion) {
        AnniversaryLinks.skip(a.id, b.id)
        revision += 1
    }

    /// A linked anniversary follows the partner's current name.
    func syncPartnerNames() {
        var changed = false
        for (oid, pid) in AnniversaryLinks.all() {
            guard let o = occasion(oid), let p = person(pid),
                  let name = AnniversaryLinks.partnerName(typed: o.partnerName, linked: .init(id: p.id, name: p.name, fullName: p.fullName)),
                  o.partnerName != name else { continue }
            o.partnerName = name
            changed = true
        }
        if changed { commit() }
    }

    /// Before a person is removed: an anniversary kept on their page and linked to someone still here moves to that
    /// person's page, with the removed person's name typed in. Links to the removed person end; the typed name stays.
    private func keepLinkedAnniversaries(leaving person: Person) {
        for o in person.occasions where o.type == .anniversary {
            guard let partner = linkedPartner(of: o), partner.id != person.id else { continue }
            o.person = partner
            o.partnerName = person.name
            AnniversaryLinks.set(nil, for: o.id)
        }
        for (oid, pid) in AnniversaryLinks.all() where pid == person.id { AnniversaryLinks.set(nil, for: oid) }
    }

    // MARK: Contacts sync

    /// Brings in every birthday the app can see in Contacts and follows date changes made there.
    /// Runs on every open and whenever Contacts changes, so people shared later (limited access) arrive too.
    @discardableResult
    func syncContacts() -> Int {
        guard ContactsService.shared.canRead else { return 0 }
        let removed = Set(defaults.stringArray(forKey: "removedContactIDs") ?? [])
        var byContact: [String: Person] = [:]
        for p in allPeople() { if let id = p.contactID { byContact[id] = p } }
        var added = 0
        var changed = false
        for c in ContactsService.shared.allContacts() {
            guard let month = c.month, let day = c.day, BirthdayParser.isValid(month: month, day: day) else { continue }
            if let person = byContact[c.id] {
                if let b = person.birthday {
                    if b.month != month || b.day != day {
                        b.month = month; b.day = day; changed = true
                    }
                    if b.birthYear == nil, let y = c.year { b.birthYear = y; changed = true }
                } else {
                    let occasion = Occasion(month: month, day: day, birthYear: c.year)
                    context.insert(occasion)
                    occasion.person = person
                    changed = true
                }
            } else if !removed.contains(c.id) {
                let person = Person(name: c.displayName, fullName: c.fullName, contactID: c.id, ring: .outer)
                person.showAgeOnCard = true   // On by default for new people (Graham, Nov 22, 2026).
                context.insert(person)
                let occasion = Occasion(month: month, day: day, birthYear: c.year)
                context.insert(occasion)
                occasion.person = person
                added += 1
                changed = true
            }
        }
        if changed {
            MomentEngine.refresh(context)
            save()
        }
        return added
    }

    // MARK: Wishes

    /// A saved idea that's a link gets the page's title and image once (Nov 21, 2026). A link typed or pasted as the
    /// idea's words becomes its link. Kept with the idea; the page isn't asked again.
    func addPreview(to wish: Wish) {
        if wish.url == nil, let found = LinkPreviews.link(in: wish.text) { wish.url = found.absoluteString }
        guard let link = wish.url.flatMap(URL.init(string:)) else { return }
        let needsTitle = wish.text.isEmpty || LinkPreviews.isOnlyALink(wish.text)
        guard needsTitle || wish.imageFile == nil else { return }
        guard !previewsAsked.contains(wish.id) else { return }
        previewsAsked.insert(wish.id)
        Task { @MainActor in
            let preview = await LinkPreviews.fetch(link)
            if needsTitle { wish.text = preview.title ?? LinkPreviews.shortName(link) }
            if wish.imageFile == nil, let image = preview.image { wish.imageFile = PhotoStore.save(image, maxSide: 900) }
            save()
        }
    }

    func addWish(to person: Person, text: String, url: String? = nil, imageFile: String? = nil, capturedAt: Date = Date()) {
        let wish = Wish(text: text, url: url, imageFile: imageFile, capturedAt: capturedAt)
        context.insert(wish)
        wish.person = person
        commit()
        addPreview(to: wish)
    }

    /// Files wishes saved from the share sheet.
    func importInbox() {
        let dir = AppGroup.inboxDir
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        var changed = false
        for file in files where file.pathExtension == "json" {
            defer { try? FileManager.default.removeItem(at: file) }
            if file.lastPathComponent.hasPrefix("photos-") {
                if let set = AppGroup.read(InboxPhotos.self, from: file) { adoptSharedPhotos(set, in: dir); changed = true }
                continue
            }
            guard let item = AppGroup.read(InboxWish.self, from: file), let person = self.person(item.personID) else { continue }
            let image = item.imageFile.flatMap { PhotoStore.adopt(fileAt: dir.appendingPathComponent($0)) }
            let wish = Wish(text: item.text, url: item.url, imageFile: image, capturedAt: item.capturedAt)
            context.insert(wish)
            wish.person = person
            changed = true
        }
        if changed { save() }
    }

    /// Keeps a person's shared photos from their days, plus 30 more, and clears the rest from the inbox.
    private func adoptSharedPhotos(_ set: InboxPhotos, in dir: URL) {
        let person = self.person(set.personID)
        let days = person?.occasions.map { (month: $0.month, day: $0.day) } ?? []
        var kept: [String] = []
        var extra = 0
        for name in set.files {
            let url = dir.appendingPathComponent(name)
            defer { try? FileManager.default.removeItem(at: url) }
            guard person != nil, let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            let near = PhotoStore.takenDate(data).map { ChosenPhotos.nearDay($0, days: days, within: 3) } ?? false
            if !near && extra >= 30 { continue }
            if let file = autoreleasepool(invoking: { PhotoStore.save(data: data) }) {
                kept.append(file)
                if !near { extra += 1 }
            }
        }
        if let person, !kept.isEmpty { person.photoFiles.insert(contentsOf: kept.reversed(), at: 0) }
    }

    // MARK: Acts

    /// C2: the user picked one thing. Replaces any earlier unfinished plan.
    func choosePlan(_ m: Moment, kind: ActKind, title: String? = nil, wish: Wish? = nil) {
        PlanStore.removeOldFlowPlans(of: m, in: context)
        let act = Act(role: .plan, kind: kind, title: title ?? wish?.text, wishID: wish?.id)
        context.insert(act)
        act.moment = m
        m.status = .planning
        commit()
    }

    /// A Handwrytten card was paid for and placed: the plan is a card, and it's done.
    func mailedCard(_ m: Moment, record: MailedCardRecord) {
        PlanStore.removeOldFlowPlans(of: m, in: context)
        let act = Act(role: .plan, kind: .card, title: MailedCardWords.title(record.cardName))
        act.cardFile = record.cover.flatMap { PhotoStore.save($0, maxSide: 1200) }
        context.insert(act)
        act.moment = m
        act.complete(.mailed)
        m.status = .done
        commit()
    }

    /// The user picked a gift and ordered it: the plan becomes that gift, done, arriving on a date.
    func markOrdered(_ m: Moment, title: String, url: String?, wish: Wish?, arrivesBy: Date) {
        var w = wish
        if w == nil, let person = m.person {
            addWish(to: person, text: title, url: url)
            w = person.wishes.first { $0.text == title && $0.status == .open }
        }
        choosePlan(m, kind: .gift, title: title, wish: w)
        m.plan?.arrivesBy = arrivesBy
        completePlan(m)
    }

    // MARK: Occasion plan (roadmap Epic 2)

    /// The user picked a step for a part. Reaching the ready step completes it; leaving it undoes that.
    /// Returns false, changing nothing, when the free plan limit stops it (roadmap 2.7); the screen offers Lifetime.
    @discardableResult
    func setStep(_ act: Act, _ step: String) -> Bool {
        if step != "open", let person = act.moment?.person,
           !PlanLimit.allows(personID: person.id, plannedPeople: plannedPeople(), hasLifetime: Purchases.shared.hasLifetime) {
            return false
        }
        PlanStore.setStep(act, to: step)
        commit()
        return true
    }

    /// People with a plan: any part moved past Not started (roadmap 2.7).
    /// A card that was paid for or sent is done, whatever the free plan limit says: the limit stops planning, never
    /// recording what already happened (Fable, PR #163 review, Nov 28, 2026).
    func recordDone(_ act: Act, _ step: String) {
        PlanStore.setStep(act, to: step)
        commit()
    }

    /// Whether the free plan limit lets this person get a new part (Lifetime, already planned, or under three).
    func canPlan(_ person: Person?) -> Bool {
        guard let person else { return true }
        return PlanLimit.allows(personID: person.id, plannedPeople: plannedPeople(), hasLifetime: Purchases.shared.hasLifetime)
    }

    /// U4: the line for Lifetime when the free plan limit stops something, naming the people with free plans.
    var planLimitLine: String? {
        PlanLimit.limitLine(names: plannedPeople().compactMap { person($0) }.map { DisplayName.plain($0.name) })
    }

    func plannedPeople() -> Set<UUID> {
        var ids = Set<UUID>()
        for m in allMoments() {
            guard let p = m.person else { continue }
            if m.planParts.contains(where: { ($0.step ?? "open") != "open" }) { ids.insert(p.id) }
        }
        return ids
    }

    /// The shelf feeds the gift (roadmap 2.5): a saved wish becomes the part's idea.
    @discardableResult
    func pickWish(_ wish: Wish, for act: Act) -> Bool {
        act.title = wish.text
        act.wishID = wish.id
        if (act.currentStep ?? "open") == "open" {
            return setStep(act, "idea")
        }
        commit()
        return true
    }

    /// A find becomes the item's idea: saved to the person's shelf with its link, then chosen for the item, with a
    /// note naming the maker and the order-by date when the item has no note yet.
    @discardableResult
    func useFind(_ find: Find, for act: Act) -> Bool {
        guard let person = act.moment?.person else { return false }
        addWish(to: person, text: find.name, url: find.url)
        guard let wish = person.wishes.first(where: { $0.text == find.name && $0.url == find.url && $0.status == .open }) else { return false }
        if act.note == nil, let due = act.moment?.dueDate { act.note = Finds.meta(find, due: due) }
        return pickWish(wish, for: act)
    }

    func dismissFind(_ find: Find, for person: Person) {
        Finds.dismiss(find.id, for: person.id)
        revision += 1
    }

    /// A link for an item (what was bought, tracking): kept with the item through a shelf entry, so nothing new is
    /// stored. Replaces the item's link if it had one from a shelf entry.
    /// Takes the link off an item (Nov 22, 2026). A link added for this item is cleared; a saved idea stays on the
    /// person's shelf and is only unlinked from the item.
    func clearLink(from act: Act) {
        if let id = act.wishID, let wish = act.moment?.person?.wishes.first(where: { $0.id == id }), wish.status == .used {
            wish.url = nil
        } else {
            act.wishID = nil
        }
        commit()
    }

    func attachLink(_ url: URL, to act: Act) {
        guard let person = act.moment?.person else { return }
        let text = act.title ?? PartSteps.displayName(kindRaw: act.kindRaw, label: act.label, title: act.title)
        if let id = act.wishID, let wish = person.wishes.first(where: { $0.id == id }) {
            wish.url = url.absoluteString
        } else {
            let wish = Wish(text: text, url: url.absoluteString)
            wish.status = .used   // a link for this item, not an idea for the shelf
            context.insert(wish)
            wish.person = person
            act.wishID = wish.id
            if act.title == nil { act.title = text }
        }
        commit()
    }

    func setRelationship(_ person: Person, _ relationship: String?) {
        person.relationship = relationship?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        commit()
    }

    // MARK: Shared holidays (roadmap Epic 1)

    /// Every person's moment for one holiday in one year, by name.
    func holidayMembers(ref: HolidayRef, year: Int) -> [Moment] {
        allMoments().filter { ref.matches(type: $0.type, partner: $0.occasion?.partnerName) && $0.year == year && $0.person != nil }
            .sorted { ($0.person?.name ?? "").localizedCaseInsensitiveCompare($1.person?.name ?? "") == .orderedAscending }
    }

    /// A person joining a shared holiday starts with what families usually plan for them (roadmap 1.6). Only a plan
    /// with nothing in it is started; nothing else is ever changed here.
    func startHolidayPlan(_ m: Moment) {
        guard m.type.kind == .holiday, !m.acts.contains(where: { $0.role == .plan }) else { return }
        for s in PartSuggestions.holidayStart(for: m.type, relationship: m.person?.relationship) {
            PlanStore.addPart(to: m, kind: s.kind, label: s.label, in: context)
        }
        commit()
    }

    /// Takes a photo off one person, with Undo (Graham, Nov 22, 2026). The picture itself is deleted only when the
    /// banner goes and no one else in Held Dear uses it; it always stays in the Photos app.
    func removePhotoWithUndo(_ file: String, from person: Person) {
        guard let index = person.photoFiles.firstIndex(of: file) else { return }
        person.photoFiles.remove(at: index)
        save()
        offerUndo("Photo removed from \(DisplayName.plain(person.name))", finish: { [weak self] in
            guard let self else { return }
            let used = allPeople().contains { $0.photoFiles.contains(file) } || OccasionPhotos.uses(file)
            if !used { PhotoStore.delete(file) }
        }, undo: { [weak self] in
            person.photoFiles.insert(file, at: min(index, person.photoFiles.count))
            self?.save()
        })
    }

    /// Adds each holiday tradition to the chosen people's coming days, once per day (Nov 22, 2026). Each lands as its
    /// own gift item with the tradition's name and givers, after the holiday's usual starting items.
    func applyTraditions(now: Date = Date()) {
        let all = Traditions.all()
        guard !all.isEmpty else { return }
        let today = Calendar.current.startOfDay(for: now)
        let moments = allMoments().filter { $0.dueDate >= today && $0.person != nil && $0.type.kind == .holiday }
        var changed = false
        for var t in all {
            guard let ref = HolidayRef(raw: t.holiday) else { continue }
            let days = moments.filter { ref.matches(type: $0.type, partner: $0.occasion?.partnerName) }
            let ids = Traditions.toAdd(t, days: days.compactMap { m in m.person.map { (m.id, $0.id) } })
            guard !ids.isEmpty else { continue }
            for m in days where ids.contains(m.id) {
                startHolidayPlan(m)
                let act = PlanStore.addPart(to: m, kind: .gift, label: t.name, in: context)
                PlanStore.setOwners(act, to: t.giverIDs)
                t.applied.append(m.id)
            }
            Traditions.upsert(t)
            changed = true
        }
        if changed { commit() }
    }

    /// Adds a person to a shared holiday and starts their plan.
    func addToHoliday(_ person: Person, ref: HolidayRef, year: Int) {
        if !person.occasions.contains(where: { ref.matches(type: $0.type, partner: $0.partnerName) }) {
            let custom = ref.type == .custom ? CustomHolidays.find(ref.name ?? "") : nil
            if ref.type == .custom && custom == nil { return }
            let occasion = Occasion(type: ref.type, month: custom?.month ?? ref.type.fixedHoliday?.month ?? 1,
                                    day: custom?.day ?? ref.type.fixedHoliday?.day ?? 1)
            occasion.partnerName = custom?.name
            context.insert(occasion)
            occasion.person = person
            MomentEngine.refresh(context)
        }
        if let m = holidayMembers(ref: ref, year: year).first(where: { $0.person?.id == person.id }) {
            startHolidayPlan(m)
        }
        commit()
    }

    // MARK: Holidays the user adds (story 2.10)

    /// Adds a holiday with the same date each year, for the people chosen.
    func addCustomHoliday(_ holiday: CustomHoliday, people: [Person], now: Date = Date()) {
        CustomHolidays.upsert(holiday)
        let year = Calendar.current.component(.year, from: now)
        for p in people { addToHoliday(p, ref: holiday.ref, year: year) }
        MomentEngine.refresh(context)
        commit()
    }

    /// Renames or moves a holiday: every person's day follows, including this year's if it hasn't happened.
    func updateCustomHoliday(old: String, to holiday: CustomHoliday) {
        CustomHolidays.upsert(holiday, replacing: old)
        let occasions = (try? context.fetch(FetchDescriptor<Occasion>())) ?? []
        for o in occasions where o.type == .custom && CustomHolidays.sameName(o.partnerName ?? "", old) {
            o.partnerName = holiday.name
            o.month = holiday.month
            o.day = holiday.day
            let today = Calendar.current.startOfDay(for: Date())
            for m in o.moments where !m.status.isSettled && m.dueDate >= today {
                m.dueDate = OccasionDates.date(month: holiday.month, day: holiday.day, year: m.year)
                m.headsUpAt = nil
            }
        }
        MomentEngine.refresh(context)
        commit()
    }

    /// Removes a holiday from every timeline. Past years stay in each person's record.
    func removeCustomHoliday(_ name: String) {
        CustomHolidays.remove(name)
        let occasions = (try? context.fetch(FetchDescriptor<Occasion>())) ?? []
        for o in occasions where o.type == .custom && CustomHolidays.sameName(o.partnerName ?? "", name) {
            context.delete(o)
        }
        commit()
    }

    /// How many people are in a holiday the user added.
    func customHolidayPeople(_ name: String) -> [Person] {
        allPeople().filter { p in p.occasions.contains { $0.type == .custom && CustomHolidays.sameName($0.partnerName ?? "", name) } }
    }

    /// Adds a part to the end of a plan: not started, from You.
    @discardableResult
    /// Opens the plan in parts for a day, starting it with three suggested parts when it has none (U7).
    func startPlan(_ m: Moment) {
        if m.planParts.isEmpty && m.plan == nil {
            for s in PartSuggestions.starter(for: m.type, relationship: m.person?.relationship) {
                _ = addPart(to: m, kind: s.kind, label: s.label)
            }
        }
        route = .plan(m.id)
    }

    func addPart(to m: Moment, kind: ActKind, label: String?) -> Act {
        let act = PlanStore.addPart(to: m, kind: kind, label: label, in: context)
        commit()
        return act
    }

    func setOwners(_ act: Act, _ ids: [UUID]) {
        PlanStore.setOwners(act, to: ids)
        commit()
    }

    /// What an item is, in the user's words ("Silk painting kit"). Empty goes back to the kind's own name.
    func setLabel(_ act: Act, _ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        act.label = trimmed.isEmpty ? nil : trimmed
        commit()
    }

    /// Takes one part out of a plan for good (feedback on build 1019). The rest of the plan, and the day, stay.
    // MARK: Remove with Undo (Nov 21, 2026)

    struct UndoNote: Equatable { let id: UUID; let text: String }
    /// The banner's line while a removal can still be undone.
    @Published var undo: UndoNote?
    /// Items hidden while their removal can be undone; removed for good when the banner goes.
    @Published var removing: Set<UUID> = []
    private var undoTask: Task<Void, Never>?
    /// For an Undo that isn't a removal (a skipped photo, Nov 22, 2026): what Undo puts back, and what happens for
    /// good once the banner goes without Undo.
    private var undoAction: (() -> Void)?
    private var undoFinish: (() -> Void)?

    /// Shows "[text] · Undo" for five seconds; Undo runs `undo`, otherwise `finish` runs when the banner goes.
    func offerUndo(_ text: String, finish: (() -> Void)? = nil, undo: @escaping () -> Void) {
        finishPendingRemoval()
        undoAction = undo
        undoFinish = finish
        let id = UUID()
        withMotion(.snappy) { self.undo = UndoNote(id: id, text: text) }
        UndoTiming.announce(text)
        undoTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(UndoTiming.seconds(voiceOver: UIAccessibility.isVoiceOverRunning)))
            guard !Task.isCancelled else { return }
            self?.finishPendingRemoval()
        }
    }

    /// Hides an item at once, shows Undo for eight seconds (longer with VoiceOver), then removes it.
    func removePartWithUndo(_ act: Act, name: String) {
        finishPendingRemoval()
        let id = act.id
        removing.insert(id)
        withMotion(.snappy) { undo = UndoNote(id: id, text: "\(name) removed") }
        UndoTiming.announce("\(name) removed")
        undoTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(UndoTiming.seconds(voiceOver: UIAccessibility.isVoiceOverRunning)))
            guard !Task.isCancelled else { return }
            self?.finishPendingRemoval()
        }
    }

    func undoRemoval() {
        undoTask?.cancel()
        undoFinish = nil
        if let action = undoAction { undoAction = nil; action() }
        if let note = undo { removing.remove(note.id) }
        withMotion(.snappy) { undo = nil }
    }

    /// Removes the hidden item for good (also when another removal starts).
    func finishPendingRemoval() {
        undoTask?.cancel()
        undoAction = nil
        if let finish = undoFinish { undoFinish = nil; finish() }
        guard let note = undo else { return }
        if let act = act(note.id) { removePart(act) }
        removing.remove(note.id)
        withMotion(.snappy) { undo = nil }
    }

    func removePart(_ act: Act) {
        guard act.role == .plan else { return }
        let moment = act.moment
        context.delete(act)
        if let moment { PlanStore.syncStatus(moment) }
        commit()
    }

    func setNote(_ act: Act, _ text: String) {
        PlanStore.setNote(act, to: text)
        commit()
    }

    func completePlan(_ m: Moment, how: ConfirmedBy = .user) {
        PlanStore.completePlan(m, how: how)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        commit()
    }

    /// The day-of message or call. Completes a matching plan, otherwise records a greeting.
    func completeGreeting(_ m: Moment, kind: ActKind, how: ConfirmedBy, photoFile: String? = nil, cardFile: String? = nil) {
        if let plan = m.plan, !plan.isDone, plan.kind == kind {
            plan.photoFile = photoFile
            plan.cardFile = cardFile
            plan.complete(how)
        } else {
            let act = Act(role: .greeting, kind: kind)
            act.photoFile = photoFile
            act.cardFile = cardFile
            act.complete(how)
            context.insert(act)
            act.moment = m
        }
        if m.status == .missed { m.status = .lateSent } else { m.status = .done }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        commit()
    }

    func letGo(_ m: Moment) {
        m.status = .letGo
        commit()
    }

    /// A card for a reason (story 2.8) goes in the person's yearly record as one line: "Get-well card, Nov 21".
    func recordCard(_ person: Person, reason: CardReason, cardImage: UIImage? = nil, now: Date = Date()) {
        // One line, not the same words twice (Graham, Nov 25, 2026); the user can add their own line to it.
        let entry = LedgerEntry(year: Calendar.current.component(.year, from: now), type: .event,
                                what: reason.recordLine(on: now), photoFile: nil, line: nil,
                                personName: person.name, momentID: nil)
        entry.cardFile = cardImage.flatMap { PhotoStore.save($0, maxSide: 2100) }
        context.insert(entry)
        entry.person = person
        commit()
    }

    /// A mailed reason card on the person's year: what it was, the message it carried, and the card's front as the
    /// picture (Graham, Nov 25, 2026).
    func recordMailedCard(_ person: Person, reason: CardReason, record: MailedCardRecord, now: Date = Date()) {
        let entry = LedgerEntry(year: Calendar.current.component(.year, from: now), type: .event,
                                what: reason.mailedRecordLine(on: now), photoFile: nil,
                                line: MailedCardWords.messageLine(record.message),
                                personName: person.name, momentID: nil)
        entry.cardFile = record.cover.flatMap { PhotoStore.save($0, maxSide: 1200) }
        context.insert(entry)
        entry.person = person
        commit()
    }

    /// E1: adds the year to the person's ledger.
    func record(_ m: Moment, line: String?) {
        guard let person = m.person else { return }
        if person.ledger.contains(where: { $0.momentID == m.id }) { return }
        let photo = m.actsInOrder.compactMap(\.photoFile).first
        let entry = LedgerEntry(year: m.year, type: m.occasion?.type ?? .birthday, what: MomentEngine.whatWasDone(m),
                                photoFile: photo, line: line?.trimmingCharacters(in: .whitespaces).nilIfEmpty,
                                personName: person.name, momentID: m.id)
        entry.cardFile = m.actsInOrder.compactMap(\.cardFile).first
        context.insert(entry)
        entry.person = person
        commit()
    }

    /// Last year's entry for the same occasion type, for C2's "Last year" line (G1).
    func lastYear(for m: Moment) -> LedgerEntry? {
        m.person?.sortedLedger.first { $0.year < m.year && $0.occasionTypeRaw == m.occasion?.typeRaw }
    }

    // MARK: Calls

    func startCall(_ m: Moment) -> Bool {
        guard let number = phone(for: m.person) else { return false }
        m.callStartedAt = Date()
        callMomentID = m.id
        save()
        return CallService.shared.call(number)
    }

    private func callConnected() {
        guard let id = callMomentID, let m = moment(id) else { return }
        callMomentID = nil
        CallService.shared.resolve()
        completeGreeting(m, kind: .call, how: .callConnected)
        route = .moment(id, .record)
    }

    /// Back from a call the app started with no connection seen: ask one question.
    private func checkReturnFromCall() {
        guard let id = callMomentID, let start = CallService.shared.pendingStart,
              Date().timeIntervalSince(start) > 5, !CallService.shared.sawConnection else { return }
        callMomentID = nil
        CallService.shared.resolve()
        route = .moment(id, .confirmCall)
    }

    // MARK: Notifications

    func handleNotification(kind: AlertKind?, momentID: UUID?, monthStart: Date?, action: String?) {
        if action == "confirm", let id = momentID { route = .moment(id, .confirmCall); return }
        guard let kind else { return }
        switch kind {
        case .wishPrompt: if let id = momentID { route = .moment(id, .wishPrompt) }
        // U7: an alert opens the plan in parts, not the single-choice screen.
        case .headsUp, .nudge: if let id = momentID, let m = moment(id) { startPlan(m) }
        case .cutoff: if let id = momentID { route = .moment(id, .nextStep) }
        case .missed: if let id = momentID { route = .moment(id, .missed) }
        case .season: if let month = monthStart { route = .season(month) }
        case .grouped: route = nil
        case .familyPrompt, .familyFollowUp:
            guard let id = momentID, let person = moment(id)?.person else { return }
            openFamilyFor = id
            route = .person(person.id)
        case .lovesPrompt:
            guard let id = momentID, let person = moment(id)?.person else { return }
            openLovesFor = person.id
            route = .person(person.id)
        case .dayOf:
            guard let id = momentID, let m = moment(id) else { return }
            switch action {
            case NotificationCategory.actionCall:
                if !startCall(m) { route = .moment(id, .photo) }
            case NotificationCategory.actionOpen:
                if let p = m.person { route = .person(p.id) }
            default:
                if phone(for: m.person) == nil, let p = m.person { route = .person(p.id) } else { route = .moment(id, .photo) }
            }
        }
    }

    func openURL(_ url: URL) {
        if url.scheme == "helddear", url.host() == "lifetime" { route = .lifetime; return }
        if url.scheme == "helddear", url.host() == "holiday",
           let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           let raw = items.first(where: { $0.name == "raw" })?.value, HolidayRef(raw: raw) != nil,
           let year = items.first(where: { $0.name == "year" })?.value.flatMap(Int.init) {
            route = .holiday(raw, year)
            return
        }
        if url.scheme == "helddear", url.host() == "item",
           let idString = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value,
           let id = UUID(uuidString: idString), act(id) != nil {
            push(.item(id))
            return
        }
        guard url.scheme == "helddear", url.host() == "moment",
              let idString = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value,
              let id = UUID(uuidString: idString) else { return }
        route = .moment(id, .auto)
    }

    // MARK: Snapshots for the share extension and widget

    /// One day as the widgets show it.
    private func widgetEntry(_ m: Moment, now: Date) -> WidgetSnapshot.Entry? {
        let days = OccasionDates.daysBetween(now, m.dueDate)
        if m.type.kind == .holiday {
            let ref = HolidayRef(type: m.type, name: m.occasion?.partnerName)
            let members = holidayMembers(ref: ref, year: m.year)
            let parts = members.flatMap(\.planParts)
            return WidgetSnapshot.Entry(momentID: m.id, name: ref.label, occasion: ref.label, dueDate: m.dueDate,
                                        detail: nil, soonLine: nil, holidayRaw: ref.raw, year: m.year,
                                        ready: parts.filter(\.isReady).count, total: parts.count, people: members.count)
        }
        guard let p = m.person else { return nil }
        let detail = m.countLine.map { $0.prefix(1).lowercased() + $0.dropFirst() }
        var soon: String?
        if days <= 3 {
            let weekday = m.dueDate.formatted(.dateTime.weekday(.wide))
            switch NextAct.make(state(for: m), now: now) {
            case .orderBy: soon = "Order today"
            case .mailBy: soon = "Mail the card today"
            default: soon = days == 0 ? "Message ready today" : "Message ready \(weekday)"
            }
        }
        let parts = m.planParts
        let nudge = m.planNudge
        return WidgetSnapshot.Entry(momentID: m.id, name: p.name, occasion: m.label, dueDate: m.dueDate, detail: detail,
                                    soonLine: soon, personID: p.id, ready: parts.filter(\.isReady).count, total: parts.count,
                                    nextStep: nudge.isEnabled && nudge.target != nil ? nudge.buttonTitle : nil)
    }

    func writeSnapshots(now: Date = Date()) {
        let people = allPeople().map { SharedPerson(id: $0.id, name: $0.name, isInner: $0.ring == .inner) }
        AppGroup.write(people, to: AppGroup.peopleURL)
        let today = Calendar.current.startOfDay(for: now)
        // A shared holiday is one entry, like Home (Nov 21, 2026).
        let coming = HolidayCollapse.collapse(MomentEngine.visibleMoments(context, now: now).filter { $0.dueDate >= today })
        let entries = coming.prefix(6).compactMap { m -> WidgetSnapshot.Entry? in widgetEntry(m, now: now) }
        let holidays = coming.filter { $0.type.kind == .holiday }.compactMap { widgetEntry($0, now: now) }
        AppGroup.write(WidgetSnapshot(next: Array(entries), writtenAt: now, holidays: holidays), to: AppGroup.widgetURL)
        let widgetPeople = entries.compactMap(\.personID).compactMap { id in allPeople().first { $0.id == id } }
        Task { @MainActor in
            for p in widgetPeople {
                guard let image = await FaceFinder.shared.portrait(for: p, side: 160) else { continue }
                try? image.jpegData(compressionQuality: 0.8)?.write(to: AppGroup.faceURL(p.id), options: .atomic)
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct PhotoChoice: Identifiable {
    var id: String
    var image: UIImage
    /// Nil for the contact photo, which is read live and copied only if picked.
    var file: String?
    var label: String
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
