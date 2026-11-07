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

my $v = read_file("Apps/ToolboxAgent/Sources/PanelView.swift");

# PanelView 增加 launcherStore
replace_once(\$v,
    "struct PanelView: View {\n    @ObservedObject var model: PanelModel\n    @ObservedObject var store: PasteStore\n    let actions: PanelActions",
    "struct PanelView: View {\n    @ObservedObject var model: PanelModel\n    @ObservedObject var store: PasteStore\n    @ObservedObject var launcherStore: LauncherStore\n    let actions: PanelActions",
    "panelProp");

# PanelView body 传 launcherStore
replace_once(\$v,
    "                        ExpandedView(\n                            model: model,\n                            store: store,\n                            actions: actions,\n                            theme: theme,\n                            isPreview: isPreview\n                        )",
    "                        ExpandedView(\n                            model: model,\n                            store: store,\n                            launcherStore: launcherStore,\n                            actions: actions,\n                            theme: theme,\n                            isPreview: isPreview\n                        )",
    "panelCall");

# ExpandedView 增加 launcherStore
replace_once(\$v,
    "struct ExpandedView: View {\n    @ObservedObject var model: PanelModel\n    @ObservedObject var store: PasteStore\n    let actions: PanelActions",
    "struct ExpandedView: View {\n    @ObservedObject var model: PanelModel\n    @ObservedObject var store: PasteStore\n    @ObservedObject var launcherStore: LauncherStore\n    let actions: PanelActions",
    "expandedProp");

# detail case .launcher
replace_once(\$v,
    "        case .launcher:\n            LauncherView(theme: theme)",
    "        case .launcher:\n            LauncherView(\n                store: launcherStore,\n                theme: theme,\n                onCollapse: actions.toggleForm,\n                onHideForPicker: actions.hidePanel,\n                onShow: actions.showPanel\n            )",
    "launcherCase");

# footer 去掉"设置"
replace_once(\$v,
    "            Spacer(minLength: 6)\n            pill(\"设置\") { actions.openMainApp() }\n        }\n        .padding(.horizontal, 14)",
    "            Spacer(minLength: 6)\n        }\n        .padding(.horizontal, 14)",
    "footer");

write_file("Apps/ToolboxAgent/Sources/PanelView.swift", $v);
