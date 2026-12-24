import Foundation

func usage() -> Never {
    print("""
    usage: zwual-probe <login-url> [--user NAME] [--no-logout] [--dump DIR]
                       [--profile FILE|-] [--print-profile]

      <login-url>      the portal login page, e.g. https://192.168.1.1/
      --user NAME      also test a real login as NAME (password is asked for)
      --no-logout      with --user: stay logged in afterwards
      --dump DIR       save every received page in DIR (to compare firmware;
                       pages can contain your user name, so do not publish them)
      --profile FILE   use this portal profile (JSON, as copied from ZWUAL
                       Settings → Portal → Copy); "-" reads it from stdin,
                       e.g.  pbpaste | zwual-probe https://fw/ --profile -
      --print-profile  print the profile as JSON at the end, to paste into
                       ZWUAL Settings → Portal → Paste

    With --user the probe asks whether the login should have succeeded, adds
    matching rules to the profile and prints it. Run it once with the right and
    once with a wrong password, passing the printed profile on with --profile.
    """)
    exit(1)
}

/// The command-line arguments.
struct ProbeOptions {
    var user: String?
    var logoutAfter = true
    var dumpDir: URL?
    var profile = PortalProfile.default
    var printProfile = false
    var loginURL: URL

    /// Reads the arguments; prints the reason and exits when they are not valid.
    static func parse(_ arguments: [String]) -> ProbeOptions {
        var args = arguments
        var urlArg: String?
        // The placeholder is replaced below, or usage() ends the program.
        var options = ProbeOptions(loginURL: URL(fileURLWithPath: "/"))
        while !args.isEmpty {
            let a = args.removeFirst()
            switch a {
            case "--user":
                if args.isEmpty { usage() }
                options.user = args.removeFirst()
            case "--no-logout": options.logoutAfter = false
            case "--dump":
                if args.isEmpty { usage() }
                let dir = URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                options.dumpDir = dir
            case "--profile":
                if args.isEmpty { usage() }
                let path = args.removeFirst()
                let text: String?
                if path == "-" {
                    text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)
                } else {
                    text = try? String(contentsOfFile: path, encoding: .utf8)
                }
                guard let text else { print("cannot read profile \(path)"); exit(1) }
                do { options.profile = try PortalProfile.fromJSON(text) } catch {
                    print("profile \(path) is not valid JSON: \(error.localizedDescription)"); exit(1)
                }
            case "--print-profile": options.printProfile = true
            case "-h", "--help": usage()
            default:            if urlArg == nil, !a.hasPrefix("-") { urlArg = a } else { usage() }
            }
        }
        guard let urlArg, let loginURL = URL(string: urlArg), loginURL.scheme != nil, loginURL.host != nil
        else { usage() }
        options.loginURL = loginURL
        return options
    }
}
