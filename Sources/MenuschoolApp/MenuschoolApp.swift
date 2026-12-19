import AppKit
import Foundation
import SwiftUI
import Sparkle

@main
struct MenuschoolApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @StateObject private var updater = SparkleUpdateController()

    var body: some Scene {
        MenuBarExtra {
            CalendarPopover(model: model)
                .frame(width: 360, height: 560)
        } label: {
            Label("Menuschool", systemImage: "graduationcap")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model, updater: updater)
                .frame(minWidth: 620, minHeight: 520)
        }
        .defaultSize(width: 680, height: 580)
    }
}

@MainActor
final class SparkleUpdateController: ObservableObject {
    let controller: SPUStandardUpdaterController
    @Published private(set) var canCheckForUpdates = false

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .assign(to: &$canCheckForUpdates)
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}

enum SchoolCalendar {
    static var current: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

struct AppSettings: Codable {
    var portalURL = ""
    var onboardingComplete = false
    var showTeacher = true
    var showRoom = true
    var use24HourTime = true
    var showWeekends = false
    var showCalendar = true
    var showClubs = true
    var showAccountInMenu = true
    var showTodayInMenu = true

    enum CodingKeys: String, CodingKey {
        case portalURL = "portal_url"
        case onboardingComplete = "onboarding_complete"
        case showTeacher = "show_teacher"
        case showRoom = "show_room"
        case use24HourTime = "use_24_hour_time"
        case showWeekends = "show_weekends"
        case showCalendar = "show_calendar"
        case showClubs = "show_clubs"
        case showAccountInMenu = "show_account_in_menu"
        case showTodayInMenu = "show_today_in_menu"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        portalURL = try values.decodeIfPresent(String.self, forKey: .portalURL) ?? ""
        onboardingComplete = try values.decodeIfPresent(Bool.self, forKey: .onboardingComplete) ?? false
        showTeacher = try values.decodeIfPresent(Bool.self, forKey: .showTeacher) ?? true
        showRoom = try values.decodeIfPresent(Bool.self, forKey: .showRoom) ?? true
        use24HourTime = try values.decodeIfPresent(Bool.self, forKey: .use24HourTime) ?? true
        showWeekends = try values.decodeIfPresent(Bool.self, forKey: .showWeekends) ?? false
        showCalendar = try values.decodeIfPresent(Bool.self, forKey: .showCalendar) ?? true
        showClubs = try values.decodeIfPresent(Bool.self, forKey: .showClubs) ?? true
        showAccountInMenu = try values.decodeIfPresent(Bool.self, forKey: .showAccountInMenu) ?? true
        showTodayInMenu = try values.decodeIfPresent(Bool.self, forKey: .showTodayInMenu) ?? true
    }
}

struct StudentInfo {
    var id: String?
    var name: String
    var email: String
    var yearGroup: String
    var form: String
    var house: String
    var school: String
    var portrait: NSImage?
    var rewards: [PupilReward]?
    var attendance: AttendanceSummary?
}

struct PupilReward: Identifiable {
    var id = UUID()
    var date: String
    var teacher: String
    var notes: String
    var reason: String
    var subject: String
}

struct AttendanceSummary {
    var totalMarks: Int
    var absentMarks: Int
    var countsFullDays: Bool

    var presentMarks: Int { max(0, totalMarks - absentMarks) }
    var presentPercentage: Int {
        guard totalMarks > 0 else { return 0 }
        return Int((Double(presentMarks) / Double(totalMarks) * 100).rounded())
    }
    var countUnit: String { countsFullDays ? "days" : "marks" }
    var countingExplanation: String {
        countsFullDays
            ? "AM or PM marks on the same date count as one full school day."
            : "The portal did not include attendance dates, so individual marks are shown."
    }
}

struct Lesson: Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var subject: String
    var period: String
    var room: String
    var teacher: String
    var isClub = false
}

struct PortalData {
    var student: StudentInfo
    var lessons: [Lesson]
    var clubs: [Lesson]
}

struct StoredCredentials: Codable {
    var email: String
    var password: String
}

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published var portalData: PortalData?
    @Published var status: String
    @Published var isLoading = false
    @Published var savedEmail = ""
    @Published var selectedDate = SchoolCalendar.current.startOfDay(for: Date())

    private var loadedWeeks = Set<String>()

    init() {
        let loaded: AppSettings
        var settingsError: String?
        let credentials: StoredCredentials?
        var credentialsError: String?
        do {
            loaded = try SettingsStore.load()
        } catch {
            loaded = AppSettings()
            settingsError = "Could not read saved preferences: \(error.localizedDescription)"
        }
        do {
            credentials = try CredentialStore.load()
        } catch {
            credentials = nil
            credentialsError = "Could not read local credentials: \(error.localizedDescription)"
        }
        settings = loaded
        savedEmail = credentials?.email ?? ""
        if let credentialsError {
            status = credentialsError
        } else if let settingsError {
            status = settingsError
        } else if loaded.portalURL.isEmpty {
            status = "Add your school portal in Settings to get started."
        } else {
            status = credentials == nil
                ? "Not signed in. Add your portal credentials in Settings."
                : "Connecting to your school portal…"
        }

        if !loaded.portalURL.isEmpty, credentials != nil {
            Task { await refresh() }
        }
    }

    func updateSettings(_ update: (inout AppSettings) -> Void) {
        update(&settings)
        do {
            try SettingsStore.save(settings)
        } catch {
            status = "Could not save preferences: \(error.localizedDescription)"
        }
    }

    func connect(portalURL: String, email: String, password: String) async {
        do {
            let normalizedURL = try PortalClient.normalizedOrigin(portalURL)
            guard !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !password.isEmpty else {
                throw PortalError.message("Enter both your school email and password.")
            }
            let credentials = StoredCredentials(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password
            )
            try CredentialStore.save(credentials)
            savedEmail = credentials.email
            updateSettings {
                $0.portalURL = normalizedURL
                $0.onboardingComplete = true
            }
            loadedWeeks.removeAll()
            portalData = nil
            await refresh(force: true)
        } catch {
            status = error.localizedDescription
        }
    }

    func savePortalURL(_ value: String) {
        do {
            let normalizedURL = try PortalClient.normalizedOrigin(value)
            let didChange = normalizedURL != settings.portalURL
            updateSettings { $0.portalURL = normalizedURL }
            if didChange {
                loadedWeeks.removeAll()
                portalData = nil
            }
            if try CredentialStore.load() != nil {
                Task { await refresh(force: true) }
            } else {
                status = "Portal saved. Add your credentials to connect."
            }
        } catch {
            status = error.localizedDescription
        }
    }

    func select(_ date: Date) {
        selectedDate = SchoolCalendar.current.startOfDay(for: date)
        guard !settings.portalURL.isEmpty,
              !loadedWeeks.contains(weekKey(for: date)) else { return }
        Task { await refresh() }
    }

    func refresh(force: Bool = false) async {
        guard !isLoading else { return }
        guard !settings.portalURL.isEmpty else {
            status = "Portal URL needed — open Settings to get started."
            return
        }
        let credentials: StoredCredentials
        do {
            guard let stored = try CredentialStore.load() else {
                status = "Not signed in. Add your portal credentials in Settings."
                return
            }
            credentials = stored
        } catch {
            status = "Could not read local credentials: \(error.localizedDescription)"
            return
        }
        guard !credentials.email.isEmpty, !credentials.password.isEmpty else {
            status = "Not signed in. Add your portal credentials in Settings."
            return
        }

        let weekStart = SchoolCalendar.current.dateInterval(of: .weekOfYear, for: selectedDate)?.start
            ?? SchoolCalendar.current.startOfDay(for: selectedDate)
        let key = weekKey(for: weekStart)
        if !force && loadedWeeks.contains(key) { return }

        isLoading = true
        status = force ? "Refreshing your timetable…" : "Signing in to your portal…"
        defer { isLoading = false }

        do {
            let client = try PortalClient(portalURL: settings.portalURL)
            let result = try await client.fetch(
                portalURL: settings.portalURL,
                username: credentials.email,
                password: credentials.password,
                weekStart: weekStart
            )
            if var current = portalData {
                let interval = SchoolCalendar.current.dateInterval(of: .weekOfYear, for: weekStart)!
                current.lessons.removeAll { interval.contains($0.start) }
                current.clubs.removeAll { interval.contains($0.start) }
                current.lessons.append(contentsOf: result.lessons)
                current.clubs.append(contentsOf: result.clubs)
                current.student = result.student
                portalData = current
            } else {
                portalData = result
            }
            loadedWeeks.insert(key)
            updateSettings { $0.onboardingComplete = true }
            status = "Connected · Updated \(Date.now.formatted(date: .omitted, time: .shortened))"
        } catch {
            status = error.localizedDescription
        }
    }

    func openPortalLogin() {
        guard let url = URL(string: settings.portalURL)?.appending(path: "login") else {
            status = "Set a valid portal address before opening its sign-in page."
            return
        }
        NSWorkspace.shared.open(url)
    }

    func signOut() {
        do {
            try CredentialStore.delete()
        } catch {
            status = "Could not remove local credentials: \(error.localizedDescription)"
            return
        }
        savedEmail = ""
        portalData = nil
        loadedWeeks.removeAll()
        status = "Signed out."
    }

    private func weekKey(for date: Date) -> String {
        let start = SchoolCalendar.current.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        return ISO8601DateFormatter().string(from: start)
    }
}

enum SettingsStore {
    private static var fileURL: URL {
        AppSupportStorage.directoryURL.appending(path: "settings.json")
    }

    static func load() throws -> AppSettings {
        try AppSupportStorage.migrateLegacyFiles()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return AppSettings() }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(AppSettings.self, from: data)
    }

    static func save(_ settings: AppSettings) throws {
        try AppSupportStorage.migrateLegacyFiles()
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}

private enum AppSupportStorage {
    private static var supportDirectoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var directoryURL: URL {
        supportDirectoryURL.appending(path: "Menuschool")
    }

    private static var legacyDirectoryURL: URL {
        supportDirectoryURL.appending(path: "Schoolview")
    }

    static func migrateLegacyFiles() throws {
        let fileManager = FileManager.default
        for fileName in ["settings.json", "credentials.json"] {
            let oldFile = legacyDirectoryURL.appending(path: fileName)
            let newFile = directoryURL.appending(path: fileName)
            guard fileManager.fileExists(atPath: oldFile.path),
                  !fileManager.fileExists(atPath: newFile.path) else {
                continue
            }

            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try fileManager.moveItem(at: oldFile, to: newFile)
            if fileName == "credentials.json" {
                try fileManager.setAttributes(
                    [.posixPermissions: 0o700],
                    ofItemAtPath: directoryURL.path
                )
                try fileManager.setAttributes(
                    [.posixPermissions: 0o600],
                    ofItemAtPath: newFile.path
                )
            }
        }
    }
}

enum CredentialStore {
    private static var fileURL: URL {
        AppSupportStorage.directoryURL.appending(path: "credentials.json")
    }

    static func load() throws -> StoredCredentials? {
        try AppSupportStorage.migrateLegacyFiles()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(StoredCredentials.self, from: data)
    }

    static func save(_ credentials: StoredCredentials) throws {
        try AppSupportStorage.migrateLegacyFiles()
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try JSONEncoder().encode(credentials).write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    static func delete() throws {
        try AppSupportStorage.migrateLegacyFiles()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}

enum PortalError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        if case .message(let value) = self { return value }
        return nil
    }
}

struct PortalClient {
    private let session: URLSession
    private let redirectDelegate: PortalRedirectDelegate

    init(portalURL: String) throws {
        let originString = try Self.normalizedOrigin(portalURL)
        guard let origin = URL(string: originString) else {
            throw PortalError.message("The saved portal URL is invalid.")
        }
        let redirectDelegate = PortalRedirectDelegate(origin: origin)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        configuration.timeoutIntervalForRequest = 25
        configuration.httpAdditionalHeaders = ["User-Agent": "Menuschool/1.0"]
        self.redirectDelegate = redirectDelegate
        session = URLSession(configuration: configuration, delegate: redirectDelegate, delegateQueue: nil)
    }

    static func normalizedOrigin(_ input: String) throws -> String {
        guard var components = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              components.host != nil,
              components.user == nil,
              components.password == nil else {
            throw PortalError.message("Enter a valid portal URL using https://, without a username or password.")
        }
        components.path = ""
        components.query = nil
        components.fragment = nil
        guard let url = components.url else {
            throw PortalError.message("The portal URL is invalid.")
        }
        return url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func fetch(portalURL: String, username: String, password: String, weekStart: Date) async throws -> PortalData {
        guard let origin = URL(string: portalURL) else {
            throw PortalError.message("The saved portal URL is invalid. Update it in Settings.")
        }
        let loginURL = endpoint("login", origin: origin)
        let stryver = try await loadStryver(from: loginURL)

        let loginAttemptURL = endpoint("api/v2/login-attempt", origin: origin)
        var attempt = URLRequest(url: loginAttemptURL)
        attempt.httpMethod = "POST"
        attempt.setValue("application/json", forHTTPHeaderField: "Accept")
        attempt.setValue("application/json", forHTTPHeaderField: "Content-Type")
        addPortalHeaders(to: &attempt, origin: origin, referer: loginURL)
        attempt.httpBody = try JSONSerialization.data(withJSONObject: [
            "type": "login-attempt",
            "id": username,
            "attributes": ["action": "init", "provider": "local"]
        ])
        let attemptJSON = try await jsonResponse(for: attempt, message: "Could not submit the email step.")
        guard let nextAction = (attemptJSON["meta"] as? [String: Any])?["next_action"] as? String else {
            throw PortalError.message("The email-step response did not include meta.next_action.")
        }
        guard nextAction == "password" else {
            throw PortalError.message("The portal requested an unexpected step: \(nextAction).")
        }

        let authURL = endpoint("api/auth", origin: origin)
        let authPayload: [String: Any] = [
            "stryver": stryver,
            "target_once_logged_in": Data(portalURL.utf8).base64EncodedString(),
            "set_session_variables": "true",
            "client_id": username,
            "client_secret": password,
            "stay_logged_in": false
        ]
        let authData = try JSONSerialization.data(withJSONObject: authPayload)
        guard let authJSON = try JSONSerialization.jsonObject(with: authData) as? [String: Any],
              let authString = String(data: try JSONSerialization.data(withJSONObject: authJSON), encoding: .utf8) else {
            throw PortalError.message("Could not prepare the portal sign-in request.")
        }
        var auth = URLRequest(url: authURL)
        auth.httpMethod = "POST"
        auth.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        auth.setValue("application/json", forHTTPHeaderField: "Content-Type")
        addPortalHeaders(to: &auth, origin: origin, referer: loginURL)
        auth.httpBody = authString.addingPercentEncoding(
            withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        )?.data(using: .utf8)
        let authJSONResponse = try await jsonResponse(for: auth, message: "Could not submit the password to the portal.")
        guard (authJSONResponse["success"] as? Bool == true),
              let token = authJSONResponse["token"] as? String,
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PortalError.message("The portal rejected the login. Check your saved email and password.")
        }

        var profileRequest = URLRequest(url: endpoint("api/student/", origin: origin))
        profileRequest.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        addReferer(to: &profileRequest, loginURL: loginURL)
        let profileJSON = try await jsonResponse(
            for: profileRequest,
            message: "Login succeeded, but the student profile could not be reached."
        )
        guard var student = parseStudent(profileJSON) else {
            throw PortalError.message("Login succeeded, but the student profile did not contain the expected details.")
        }

        if let pupilID = student.id {
            let pathCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            let escapedID = pupilID.addingPercentEncoding(withAllowedCharacters: pathCharacters) ?? pupilID
            let rewardsJSON = try? await optionalJSON(
                URLRequest(url: endpoint("api/pupil/\(escapedID)/reward", origin: origin)),
                referer: loginURL
            )
            if let rewardsJSON {
                student.rewards = parseRewards(rewardsJSON)
            }
            let attendanceJSON = try? await optionalJSONValue(
                URLRequest(url: endpoint("api/pupil/\(escapedID)/attendance", origin: origin)),
                referer: loginURL
            )
            if let attendanceJSON {
                student.attendance = parseAttendance(attendanceJSON)
            }
        }

        if let dashboard = try? await optionalJSON(
            URLRequest(url: endpoint("api/student/current/dashboard", origin: origin)),
            referer: loginURL
        ), let widgetID = rewardsWidgetID(dashboard) {
            var htmlRequest = URLRequest(url: endpoint("rewards/\(widgetID)", origin: origin))
            htmlRequest.setValue("text/html", forHTTPHeaderField: "Accept")
            addReferer(to: &htmlRequest, loginURL: loginURL)
            if let (data, response) = try? await session.data(for: htmlRequest),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let html = String(data: data, encoding: .utf8) {
                student.portrait = extractPortrait(html)
            }
        }

        let interval = SchoolCalendar.current.dateInterval(of: .weekOfYear, for: weekStart)
            ?? DateInterval(start: weekStart, duration: 7 * 24 * 60 * 60)
        let lessonsJSON = try await rangedJSON(
            path: "api/calendar-entry/timetable",
            origin: origin,
            interval: interval,
            referer: loginURL
        )
        let clubsJSON = try? await rangedJSON(
            path: "api/cocurricular-event",
            origin: origin,
            interval: interval,
            referer: loginURL
        )
        let lessons = parseLessons(lessonsJSON).filter { interval.contains($0.start) }
        let clubs = (clubsJSON.map { parseLessons($0, isClub: true) } ?? []).filter { interval.contains($0.start) }
        return PortalData(student: student, lessons: lessons, clubs: clubs)
    }

    private func loadStryver(from loginURL: URL) async throws -> String {
        var request = URLRequest(url: loginURL)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try requireSuccess(response, message: "Could not load the portal login page.")
        guard let html = String(data: data, encoding: .utf8) else {
            throw PortalError.message("Could not read the portal login page.")
        }
        let patterns = [
            #"(?i)["']?stryver["']?\s*[:=]\s*["']([A-Za-z0-9_-]{12,})["']"#,
            #"(?i)name=["']stryver["'][^>]*value=["']([^"']+)["']"#,
            #"(?i)value=["']([^"']+)["'][^>]*name=["']stryver["']"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                return String(html[range])
            }
        }
        throw PortalError.message("Could not find the current stryver value. The portal may have changed its login page.")
    }

    private func rangedJSON(path: String, origin: URL, interval: DateInterval, referer: URL) async throws -> [String: Any] {
        var components = URLComponents(url: endpoint(path, origin: origin), resolvingAgainstBaseURL: false)!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        components.queryItems = [
            URLQueryItem(name: "filter[start][gte]", value: formatter.string(from: interval.start)),
            URLQueryItem(name: "filter[start][lt]", value: formatter.string(from: interval.end))
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        addReferer(to: &request, loginURL: referer)
        return try await jsonResponse(for: request, message: "Could not reach \(path).")
    }

    private func optionalJSONValue(_ request: URLRequest, referer: URL) async throws -> Any {
        var request = request
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        addReferer(to: &request, loginURL: referer)
        let (data, response) = try await session.data(for: request)
        try requireSuccess(response, message: "Could not load optional portal data.")
        return try JSONSerialization.jsonObject(with: data)
    }

    private func optionalJSON(_ request: URLRequest, referer: URL) async throws -> [String: Any] {
        guard let json = try await optionalJSONValue(request, referer: referer) as? [String: Any] else {
            throw PortalError.message("The portal returned an unreadable optional-data response.")
        }
        return json
    }

    private func jsonResponse(for request: URLRequest, message: String) async throws -> [String: Any] {
        let (data, response) = try await session.data(for: request)
        try requireSuccess(response, message: message)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PortalError.message("The portal returned an unreadable JSON response.")
        }
        return json
    }

    private func requireSuccess(_ response: URLResponse, message: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw PortalError.message(message)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PortalError.message("\(message) HTTP \(http.statusCode).")
        }
    }

    private func endpoint(_ path: String, origin: URL) -> URL {
        URL(string: path, relativeTo: origin.appending(path: "/"))!.absoluteURL
    }

    private func addPortalHeaders(to request: inout URLRequest, origin: URL, referer: URL) {
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
        addReferer(to: &request, loginURL: referer)
        request.setValue("XmlHttpRequest", forHTTPHeaderField: "X-Requested-With")
    }

    private func addReferer(to request: inout URLRequest, loginURL: URL) {
        request.setValue(loginURL.absoluteString, forHTTPHeaderField: "Referer")
    }

    private func parseStudent(_ json: [String: Any]) -> StudentInfo? {
        guard let record = (json["data"] as? [[String: Any]])?.first,
              let attributes = record["attributes"] as? [String: Any],
              let first = (attributes["first_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let last = (attributes["last_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !first.isEmpty, !last.isEmpty else { return nil }
        let relationships = record["relationships"] as? [String: Any] ?? [:]
        let id = record["id"].map(String.init(describing:))
        return StudentInfo(
            id: id,
            name: "\(first) \(last)",
            email: attributes["email"] as? String ?? "Not available",
            yearGroup: relationshipName("year_group", in: relationships),
            form: relationshipID("form", in: relationships),
            house: relationshipID("academic_house", in: relationships),
            school: relationshipName("school", in: relationships),
            portrait: nil,
            rewards: nil,
            attendance: nil
        )
    }

    private func relationshipID(_ name: String, in relationships: [String: Any]) -> String {
        let data = (relationships[name] as? [String: Any])?["data"] as? [String: Any]
        guard let id = data?["id"] else { return "Not available" }
        return String(describing: id)
    }

    private func relationshipName(_ name: String, in relationships: [String: Any]) -> String {
        let data = (relationships[name] as? [String: Any])?["data"] as? [String: Any]
        let attributes = data?["attributes"] as? [String: Any]
        return attributes?["name"] as? String ?? relationshipID(name, in: relationships)
    }

    private func parseRewards(_ json: [String: Any]) -> [PupilReward]? {
        guard let rows = json["pupilRewards"] as? [[String: Any]] else { return nil }
        return rows.compactMap { row in
            guard let date = row["date"] as? String else { return nil }
            return PupilReward(
                date: date,
                teacher: row["teacher"] as? String ?? "",
                notes: row["notes"] as? String ?? "",
                reason: row["reason"] as? String ?? "",
                subject: row["subject"] as? String ?? ""
            )
        }
    }

    private func parseAttendance(_ value: Any) -> AttendanceSummary? {
        let json = value as? [String: Any]
        let rows = (value as? [Any])
            ?? json?["attendances"] as? [Any]
            ?? json?["pupilAttendance"] as? [Any]
            ?? json?["attendance"] as? [Any]
            ?? json?["data"] as? [Any]
        guard let rows else { return nil }
        let marks = rows.compactMap { $0 as? [String: Any] }
        let datedMarks = marks.compactMap { row -> (String, Bool)? in
            guard let day = attendanceDay(in: row) else { return nil }
            return (day, isAbsence(row))
        }
        if datedMarks.count == rows.count {
            var absentByDay: [String: Bool] = [:]
            for (day, absent) in datedMarks {
                absentByDay[day, default: false] = absentByDay[day, default: false] || absent
            }
            return AttendanceSummary(
                totalMarks: absentByDay.count,
                absentMarks: absentByDay.values.filter { $0 }.count,
                countsFullDays: true
            )
        }
        return AttendanceSummary(
            totalMarks: rows.count,
            absentMarks: marks.filter(isAbsence).count,
            countsFullDays: false
        )
    }

    private func isAbsence(_ row: [String: Any]) -> Bool {
        ["attendanceType", "name"].contains { field in
            guard let value = row[field] as? String else { return false }
            let normalized = value.lowercased()
            return normalized.contains("absent") || normalized.contains("absence")
                || normalized.contains("authorised") || normalized.contains("authorized")
        }
    }

    private func attendanceDay(in row: [String: Any]) -> String? {
        for field in ["date", "attendanceDate", "attendance_date", "day", "start"] {
            guard let value = row[field] as? String else { continue }
            let day = String(value.prefix(10))
            if day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                return day
            }
            if let date = Self.parseDate(value) {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = .current
                formatter.dateFormat = "yyyy-MM-dd"
                return formatter.string(from: date)
            }
        }
        return nil
    }

    private func rewardsWidgetID(_ json: [String: Any]) -> String? {
        guard let data = (json["data"] as? [[String: Any]])?.first,
              let relationships = data["relationships"] as? [String: Any],
              let widgets = relationships["widgets"] as? [String: Any],
              let rows = widgets["data"] as? [[String: Any]] else { return nil }
        for widget in rows {
            let title = ((widget["attributes"] as? [String: Any])?["title"] as? String ?? "").lowercased()
            if title.contains("reward"), let id = widget["id"] {
                return String(describing: id)
            }
        }
        return nil
    }

    private func parseLessons(_ json: [String: Any], isClub: Bool = false) -> [Lesson] {
        guard let rows = json["data"] as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let attributes = row["attributes"] as? [String: Any],
                  let startString = attributes["start"] as? String,
                  let endString = attributes["end"] as? String,
                  let start = Self.parseDate(startString),
                  let end = Self.parseDate(endString) else { return nil }
            let staff = (row["relationships"] as? [String: Any])?["staff"] as? [String: Any]
            let staffData = staff?["data"] as? [String: Any]
            let staffName = (staffData?["attributes"] as? [String: Any])?["name"] as? String
            return Lesson(
                start: start,
                end: end,
                subject: attributes["name"] as? String ?? "Lesson",
                period: attributes["period_name"] as? String ?? "",
                room: attributes["location"] as? String ?? "Room not listed",
                teacher: staffName ?? "Teacher not listed",
                isClub: isClub
            )
        }.sorted { $0.start < $1.start }
    }

    private static func parseDate(_ value: String) -> Date? {
        let standard = ISO8601DateFormatter()
        if let date = standard.date(from: value) { return date }
        standard.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return standard.date(from: value)
    }

    private func extractPortrait(_ html: String) -> NSImage? {
        let pattern = #"(?is)<img\b[^>]*\bsrc\s*=\s*["']data:image/png;base64,([A-Za-z0-9+/=]+)["'][^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        for match in regex.matches(in: html, range: range) {
            guard let encodedRange = Range(match.range(at: 1), in: html),
                  let imageData = Data(base64Encoded: String(html[encodedRange])),
                  imageData.count >= 24,
                  imageData.prefix(8) == Data([137, 80, 78, 71, 13, 10, 26, 10]) else { continue }
            let width = imageData[16..<20].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let height = imageData[20..<24].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            if width >= 100, height >= 120, height > width, height <= width * 2 {
                return NSImage(data: imageData)
            }
        }
        return nil
    }
}

final class PortalRedirectDelegate: NSObject, URLSessionTaskDelegate {
    private let allowedOrigin: URL

    init(origin: URL) {
        allowedOrigin = origin
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url, sameOrigin(target) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    private func sameOrigin(_ url: URL) -> Bool {
        guard let allowed = URLComponents(url: allowedOrigin, resolvingAgainstBaseURL: false),
              let candidate = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let allowedPort = allowed.port ?? (allowed.scheme?.lowercased() == "https" ? 443 : 80)
        let candidatePort = candidate.port ?? (candidate.scheme?.lowercased() == "https" ? 443 : 80)
        return allowed.scheme?.lowercased() == candidate.scheme?.lowercased()
            && allowed.host?.lowercased() == candidate.host?.lowercased()
            && allowedPort == candidatePort
    }
}

struct CalendarPopover: View {
    @ObservedObject var model: AppModel
    private var lessonsForDay: [Lesson] {
        let lessons = model.portalData?.lessons.filter { SchoolCalendar.current.isDate($0.start, inSameDayAs: model.selectedDate) } ?? []
        let clubs = model.settings.showClubs
            ? model.portalData?.clubs.filter { SchoolCalendar.current.isDate($0.start, inSameDayAs: model.selectedDate) } ?? []
            : []
        return (lessons + clubs).sorted { $0.start < $1.start }
    }

    private var weekDays: [Date] {
        guard let interval = SchoolCalendar.current.dateInterval(of: .weekOfYear, for: model.selectedDate) else { return [] }
        let count = model.settings.showWeekends ? 7 : 5
        return (0..<count).compactMap { SchoolCalendar.current.date(byAdding: .day, value: $0, to: interval.start) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.settings.showCalendar {
                dateNavigation
                dayStrip
                schedule
            } else {
                EmptyStateView(title: "Timetable hidden", symbol: "calendar",
                               message: "Turn on “Show calendar and timetable” in Settings.")
            }
            accountDetails
            footer
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.12), radius: 24, y: 8)
        .task {
            if model.portalData == nil && !model.settings.portalURL.isEmpty {
                await model.refresh()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "graduationcap.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("Menuschool").font(.headline.weight(.semibold))
                if model.settings.showAccountInMenu {
                    Text(model.portalData?.student.name ?? "School timetable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            StatusBadge(text: model.isLoading ? "Syncing" : (model.portalData == nil ? "Not connected" : "Up to date"),
                        isConnected: model.portalData != nil)
        }
        .padding(.bottom, 12)
    }

    private var dateNavigation: some View {
        HStack {
            Button {
                moveDay(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.plain)
            .frame(width: 30, height: 30)
            .background(.thinMaterial, in: Circle())
            .accessibilityLabel("Previous day")
            Spacer()
            VStack(spacing: 2) {
                Text(model.selectedDate.formatted(.dateTime.weekday(.wide).day()))
                    .font(.title3.weight(.semibold))
                Text(model.selectedDate.formatted(.dateTime.month(.wide).year()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.settings.showTodayInMenu {
                Button("Today") { model.select(Date()) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.accentColor)
            }
            Button {
                moveDay(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.plain)
            .frame(width: 30, height: 30)
            .background(.thinMaterial, in: Circle())
            .accessibilityLabel("Next day")
        }
        .padding(.vertical, 7)
    }

    private var dayStrip: some View {
        HStack(spacing: 5) {
            ForEach(weekDays, id: \.self) { date in
                Button {
                    model.select(date)
                } label: {
                    VStack(spacing: 4) {
                        Text(date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(date.formatted(.dateTime.day()))
                            .font(.callout.weight(SchoolCalendar.current.isDate(date, inSameDayAs: model.selectedDate) ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if SchoolCalendar.current.isDate(date, inSameDayAs: model.selectedDate) {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(.thinMaterial)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 1)
                                }
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
            }
        }
        .padding(.bottom, 10)
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Timetable").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(lessonsForDay.count) \(lessonsForDay.count == 1 ? "event" : "events")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if model.isLoading && model.portalData == nil {
                ProgressView("Loading timetable…")
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else if lessonsForDay.isEmpty {
                EmptyStateView(title: "No events scheduled", symbol: "sun.max",
                               message: model.portalData == nil ? model.status : "Enjoy the free time.")
                    .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(lessonsForDay) { lesson in
                            LessonRow(lesson: lesson, settings: model.settings)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 260)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var accountDetails: some View {
        if let student = model.portalData?.student {
            Divider().padding(.vertical, 6)
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    if let attendance = student.attendance {
                        HStack {
                            Label("Attendance", systemImage: "chart.pie")
                            Spacer()
                            Text("\(attendance.presentPercentage)% present")
                                .foregroundStyle(.secondary)
                        }
                        Text("\(attendance.presentMarks) present · \(attendance.absentMarks) absent · \(attendance.totalMarks) \(attendance.countUnit)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(attendance.countingExplanation)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let rewards = student.rewards {
                        Text("House points · \(rewards.count)")
                            .font(.subheadline.weight(.medium))
                        ForEach(rewards.prefix(4)) { reward in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reward.reason.isEmpty ? "House point" : reward.reason)
                                if !reward.notes.isEmpty {
                                    Text(reward.notes).font(.caption).foregroundStyle(.secondary)
                                }
                                Text([reward.date, reward.teacher, reward.subject].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                Label("Account details", systemImage: "person.crop.circle")
                    .font(.subheadline.weight(.medium))
            }
            .font(.subheadline)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.portalData == nil || model.status.localizedCaseInsensitiveContains("could")
                || model.status.localizedCaseInsensitiveContains("not signed")
                || model.status.localizedCaseInsensitiveContains("http") {
                Text(model.status)
                    .font(.caption)
                    .foregroundColor(model.portalData == nil ? .secondary : .red)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(model.status).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button {
                    Task { await model.refresh(force: true) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.isLoading)
                .buttonStyle(.borderless)
                Spacer()
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.borderless)
                Spacer()
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("Quit", systemImage: "power")
                }
                .buttonStyle(.borderless)
            }
            .font(.caption)
        }
        .padding(.top, 7)
    }

    private func moveDay(_ amount: Int) {
        guard let nextDate = SchoolCalendar.current.date(byAdding: .day, value: amount, to: model.selectedDate) else { return }
        var candidate = nextDate
        while !model.settings.showWeekends && [1, 7].contains(SchoolCalendar.current.component(.weekday, from: candidate)) {
            guard let step = SchoolCalendar.current.date(byAdding: .day, value: amount, to: candidate) else { break }
            candidate = step
        }
        model.select(candidate)
    }
}

struct EmptyStateView: View {
    var title: String
    var symbol: String
    var message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(title).font(.subheadline.weight(.medium))
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
        .padding(.horizontal, 12)
    }
}

struct LessonRow: View {
    var lesson: Lesson
    var settings: AppSettings

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(time(lesson.start))
                Text(time(lesson.end))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 52, alignment: .leading)

            RoundedRectangle(cornerRadius: 2)
                .fill(lesson.isClub ? Color.purple : Color.accentColor)
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(lesson.subject).font(.subheadline.weight(.semibold))
                    if lesson.isClub {
                        Text("CLUB")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.purple.opacity(0.12), in: Capsule())
                            .foregroundStyle(.purple)
                    }
                }
                let metadata = [
                    lesson.period,
                    settings.showRoom ? lesson.room : "",
                    settings.showTeacher ? lesson.teacher : ""
                ].filter { !$0.isEmpty && $0 != "Room not listed" && $0 != "Teacher not listed" }
                if !metadata.isEmpty {
                    Text(metadata.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(settings.use24HourTime
            ? Date.FormatStyle(date: .omitted, time: .shortened).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
            : Date.FormatStyle(date: .omitted, time: .shortened))
    }
}

struct StatusBadge: View {
    var text: String
    var isConnected: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isConnected ? .green : .orange)
                .frame(width: 6, height: 6)
            Text(text).font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background((isConnected ? Color.green : Color.orange).opacity(0.12), in: Capsule())
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: SparkleUpdateController
    @State private var portalURL = ""
    @State private var email = ""
    @State private var password = ""
    @State private var isSaving = false
    @State private var selectedTab: SettingsTab? = .general
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selectedTab) {
                Label("General", systemImage: "slider.horizontal.3")
                    .tag(SettingsTab.general)
                Label("Account", systemImage: "person.crop.circle")
                    .tag(SettingsTab.account)
                Label("About", systemImage: "info.circle")
                    .tag(SettingsTab.about)
            }
            .listStyle(.sidebar)
            .navigationTitle("Menuschool")
        } detail: {
            Group {
                switch selectedTab {
                case .account: accountPage
                case .about: aboutPage
                default: generalPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .navigationTitle(selectedTab?.title ?? "Settings")
            .toolbar(removing: .sidebarToggle)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 10) {
                        Text(selectedTab?.title ?? "Settings")
                            .font(.headline)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                columnVisibility = columnVisibility == .all ? .detailOnly : .all
                            }
                        } label: {
                            Image(systemName: columnVisibility == .all ? "sidebar.left" : "sidebar.right")
                        }
                        .buttonStyle(.plain)
                        .help(columnVisibility == .all ? "Hide sidebar" : "Show sidebar")
                        .accessibilityLabel(columnVisibility == .all ? "Hide sidebar" : "Show sidebar")
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            portalURL = model.settings.portalURL
            email = model.savedEmail
        }
    }

    private var generalPage: some View {
        Form {
            Section {
                TextField(
                    "Portal address",
                    text: $portalURL,
                    prompt: Text("Paste your school portal URL")
                )
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Text("Enter the web address where you sign in to view your timetable. Menuschool uses its HTTPS site to load your timetable and profile. A path such as /login is optional.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Button("Save Portal") { model.savePortalURL(portalURL) }
                            .disabled(portalURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Open Portal Login") { model.openPortalLogin() }
                            .buttonStyle(.link)
                            .disabled(model.settings.portalURL.isEmpty)
                    }
                }
            } header: {
                Text("School portal")
            }

            Section("Timetable") {
                Toggle("Show teacher names", isOn: setting(\.showTeacher))
                Toggle("Show room locations", isOn: setting(\.showRoom))
                Toggle("Use 24-hour time", isOn: setting(\.use24HourTime))
                Toggle("Show weekends", isOn: setting(\.showWeekends))
                Toggle("Show calendar and timetable", isOn: setting(\.showCalendar))
                Toggle("Include clubs and co-curricular events", isOn: setting(\.showClubs))
            }

            Section("Menu bar") {
                Toggle("Show student name", isOn: setting(\.showAccountInMenu))
                Toggle("Show Today button", isOn: setting(\.showTodayInMenu))
            }
            if !model.status.isEmpty {
                Section {
                    Label(model.status, systemImage: model.portalData == nil ? "info.circle" : "checkmark.circle")
                        .font(.caption)
                        .foregroundColor(model.portalData == nil ? .secondary : .green)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .navigationTitle("Settings")
    }

    private var accountPage: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Group {
                        if let portrait = model.portalData?.student.portrait {
                            Image(nsImage: portrait).resizable().scaledToFill()
                        } else {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 48, height: 48)
                    .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.portalData?.student.name ?? "Not signed in")
                            .font(.headline)
                        Text(model.portalData?.student.email ?? model.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusBadge(text: model.portalData == nil ? "Not connected" : "Connected",
                                isConnected: model.portalData != nil)
                }
            } header: {
                Text("Portal account")
            }

            Section("Sign-in details") {
                TextField("School email", text: $email)
                    .textContentType(.username)
                    .textFieldStyle(.roundedBorder)
                SecureField("Portal password", text: $password)
                    .textContentType(.password)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Text("Credentials are stored locally as unencrypted plain text.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button {
                        Task {
                            isSaving = true
                            await model.connect(portalURL: portalURL, email: email, password: password)
                            password = ""
                            isSaving = false
                        }
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Save & Connect")
                        }
                    }
                    .disabled(isSaving || portalURL.isEmpty || email.isEmpty || password.isEmpty)
                }
            }

            Section("Storage warning") {
                Label {
                    Text("Your school email and password are saved unencrypted in ~/Library/Application Support/Menuschool/credentials.json. Anyone with access to your Mac account or its backups can read them. Sign Out removes this file. Older Keychain entries from the Rust app are not read or migrated.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .font(.caption)
            }

            if let student = model.portalData?.student {
                Section("Student profile") {
                    LabeledContent("Year group", value: student.yearGroup)
                    LabeledContent("Form", value: student.form)
                    LabeledContent("Academic house", value: student.house)
                    LabeledContent("School", value: student.school)
                }
                if let attendance = student.attendance {
                    Section("Attendance") {
                        LabeledContent("Present", value: "\(attendance.presentPercentage)%")
                        LabeledContent(
                            attendance.countsFullDays ? "Days" : "Marks",
                            value: "\(attendance.presentMarks) present · \(attendance.absentMarks) absent"
                        )
                        Text(attendance.countingExplanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let rewards = student.rewards {
                    Section("House points · \(rewards.count)") {
                        if rewards.isEmpty {
                            Text("No rewards recorded").foregroundStyle(.secondary)
                        } else {
                            ForEach(rewards.prefix(8)) { reward in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(reward.reason.isEmpty ? "House point" : reward.reason)
                                        .font(.subheadline.weight(.medium))
                                    if !reward.notes.isEmpty { Text(reward.notes).font(.caption) }
                                    Text([reward.date, reward.teacher, reward.subject].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            Section {
                HStack {
                    Button("Open Portal Login") { model.openPortalLogin() }
                        .disabled(model.settings.portalURL.isEmpty)
                    Spacer()
                    Button("Sign Out", role: .destructive) { model.signOut() }
                        .disabled(model.savedEmail.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }

    private var aboutPage: some View {
        Form {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Menuschool").font(.title2.weight(.semibold))
                        Text("Version 1.0 · macOS").font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "graduationcap.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                }
                .padding(.vertical, 8)
            }
            Section("Privacy & legal") {
                Text("Menuschool is an independent app, not approved or endorsed by any school or portal operator. Use at your own risk; verify important records in the portal.")
                Text("Credentials are stored unencrypted as plain text in a local file. Sign-in details and requested records are sent directly to your configured HTTPS portal. Preferences are stored locally. Menuschool does not collect analytics.")
            }
            Section("Software updates") {
                Button {
                    updater.checkForUpdates()
                } label: {
                    Label("Check for Updates…", systemImage: "arrow.clockwise")
                }
                .disabled(!updater.canCheckForUpdates)
                Text("Updates are delivered through Sparkle from the Menuschool release feed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }

    private func setting(_ keyPath: WritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { value in model.updateSettings { $0[keyPath: keyPath] = value } }
        )
    }

}

private enum SettingsTab: Hashable {
    case general
    case account
    case about

    var title: String {
        switch self {
        case .general: "Settings"
        case .account: "Account"
        case .about: "About"
        }
    }
}
