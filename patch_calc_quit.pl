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

# AppDelegate 退出时连同主 App 一起退
my $ad = read_file("Apps/ToolboxAgent/Sources/AppDelegate.swift");
replace_once(\$ad,
    "    @objc private func quit() {\n        NSApp.terminate(nil)\n    }",
    "    @objc private func quit() {\n        NSRunningApplication\n            .runningApplications(withBundleIdentifier: \"local.toolbox.main\")\n            .forEach { $0.terminate() }\n        NSApp.terminate(nil)\n    }",
    "appDelegateQuit");
write_file("Apps/ToolboxAgent/Sources/AppDelegate.swift", $ad);

# 计算器自动聚焦 + 请求面板成为 key
my $mv = read_file("Apps/ToolboxAgent/Sources/ModulesViews.swift");
replace_once(\$mv, <<'OLD', <<'NEW', "calcProp");
struct CalculatorView: View {
    let theme: ThemeTokens

    @State private var expression = ""
    @State private var result = ""
OLD
struct CalculatorView: View {
    let theme: ThemeTokens
    var onBecomeKey: () -> Void = {}

    @State private var expression = ""
    @State private var result = ""
    @FocusState private var focused: Bool
NEW
replace_once(\$mv,
    "                .onSubmit(evaluate)",
    "                .focused($focused)\n                .onSubmit(evaluate)",
    "calcFocus");
replace_once(\$mv,
    "        .padding(14)\n    }\n\n    private func calculatorKey",
    "        .padding(14)\n        .onAppear {\n            onBecomeKey()\n            DispatchQueue.main.async {\n                focused = true\n            }\n        }\n    }\n\n    private func calculatorKey",
    "calcAppear");
write_file("Apps/ToolboxAgent/Sources/ModulesViews.swift", $mv);

# PanelView 传 onBecomeKey
my $pv = read_file("Apps/ToolboxAgent/Sources/PanelView.swift");
replace_once(\$pv,
    "        case .calculator:\n            CalculatorView(theme: theme)",
    "        case .calculator:\n            CalculatorView(theme: theme, onBecomeKey: actions.becomeKey)",
    "calcCase");
write_file("Apps/ToolboxAgent/Sources/PanelView.swift", $pv);
