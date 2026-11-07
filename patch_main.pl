use strict;
use warnings;
use utf8;

sub read_file {
    my ($f) = @_;
    open my $fh, '<:encoding(UTF-8)', $f or die "open $f: $!";
    local $/; my $s = <$fh>; close $fh; return $s;
}
sub write_file {
    my ($f, $s) = @_;
    open my $out, '>:encoding(UTF-8)', $f or die "write $f: $!";
    print $out $s; close $out; print "patched $f\n";
}
sub replace_once {
    my ($s_ref, $old, $new, $label) = @_;
    my $count = () = $$s_ref =~ /\Q$old\E/g;
    die "$label count=$count\n" unless $count == 1;
    $$s_ref =~ s/\Q$old\E/$new/;
}

my $m = read_file("Apps/ToolboxMain/Sources/ToolboxMainApp.swift");

replace_once(\$m, <<'OLD', <<'NEW', "appStruct");
@main
struct ToolboxMainApp: App {
    var body: some Scene {
        WindowGroup("工具箱设置") {
            SettingsView()
        }
        .windowResizability(.contentSize)
    }
}
OLD
@main
struct ToolboxMainApp: App {
    @NSApplicationDelegateAdaptor(MainAppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("工具箱设置", id: "settings") {
            SettingsView()
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

@MainActor
final class MainAppDelegate: NSObject, NSApplicationDelegate {
    static var openSettingsWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.showSettingsNotification),
            object: nil,
            queue: .main
        ) { _ in
            MainAppDelegate.openSettingsWindow?()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            MainAppDelegate.openSettingsWindow?()
        }
        return true
    }
}
NEW

replace_once(\$m,
    "struct SettingsView: View {\n    private let defaults = UserDefaults(suiteName: SharedKeys.suiteName)",
    "struct SettingsView: View {\n    @Environment(\\.openWindow) private var openWindow\n    private let defaults = UserDefaults(suiteName: SharedKeys.suiteName)",
    "openWindowEnv");

replace_once(\$m,
    "        .onAppear(perform: loadState)",
    "        .onAppear {\n            MainAppDelegate.openSettingsWindow = { [openWindow] in openWindow(id: \"settings\") }\n            loadState()\n        }",
    "onAppear");

write_file("Apps/ToolboxMain/Sources/ToolboxMainApp.swift", $m);
