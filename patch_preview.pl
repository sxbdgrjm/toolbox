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

# --- 拖拽手柄加抓手光标 ---
my $handle = read_file("Apps/ToolboxAgent/Sources/WindowDragHandle.swift");
replace_once(\$handle,
    "    override var acceptsFirstResponder: Bool { false }",
    "    override var acceptsFirstResponder: Bool { false }\n\n    override func resetCursorRects() {\n        addCursorRect(bounds, cursor: .openHand)\n    }",
    "cursor");
write_file("Apps/ToolboxAgent/Sources/WindowDragHandle.swift", $handle);

# --- PanelView 增加预览开关 ---
my $view = read_file("Apps/ToolboxAgent/Sources/PanelView.swift");

replace_once(\$view,
    "    var solidBackground: Bool = false\n",
    "    var solidBackground: Bool = false\n    /// 离屏预览（ImageRenderer 无法渲染 NSViewRepresentable）\n    var isPreview: Bool = false\n",
    "panelPreviewFlag");

replace_once(\$view,
    "                        BallView(theme: theme, actions: actions)",
    "                        BallView(theme: theme, actions: actions, isPreview: isPreview)",
    "ballCall");

replace_once(\$view,
    "                        ExpandedView(model: model, snippets: snippets, actions: actions, theme: theme)",
    "                        ExpandedView(model: model, snippets: snippets, actions: actions, theme: theme, isPreview: isPreview)",
    "expandedCall");

# BallView 属性
replace_once(\$view,
    "struct BallView: View {\n    let theme: ThemeTokens\n    let actions: PanelActions\n    @State private var hovering = false",
    "struct BallView: View {\n    let theme: ThemeTokens\n    let actions: PanelActions\n    var isPreview: Bool = false\n    @State private var hovering = false",
    "ballProp");

# BallView overlay 条件化
my $ball_old = <<'BALL_OLD';
        .overlay(
            WindowDragHandle(
                onClick: { actions.toggleForm() },
                onDragEnd: { actions.dragFinished() },
                menuItems: [
                    ("展开面板", { actions.toggleForm() }),
                    ("切换主题", { actions.cycleTheme() }),
                    ("打开设置…", { actions.openMainApp() }),
                    ("退出工具箱", { actions.quit() }),
                ]
            )
        )
BALL_OLD
my $ball_new = <<'BALL_NEW';
        .overlay {
            if !isPreview {
                WindowDragHandle(
                    onClick: { actions.toggleForm() },
                    onDragEnd: { actions.dragFinished() },
                    menuItems: [
                        ("展开面板", { actions.toggleForm() }),
                        ("切换主题", { actions.cycleTheme() }),
                        ("打开设置…", { actions.openMainApp() }),
                        ("退出工具箱", { actions.quit() }),
                    ]
                )
            }
        }
BALL_NEW
replace_once(\$view, $ball_old, $ball_new, "ballOverlay");

# ExpandedView 属性
replace_once(\$view,
    "struct ExpandedView: View {\n    @ObservedObject var model: PanelModel\n    let snippets: [Snippet]\n    let actions: PanelActions\n    let theme: ThemeTokens",
    "struct ExpandedView: View {\n    @ObservedObject var model: PanelModel\n    let snippets: [Snippet]\n    let actions: PanelActions\n    let theme: ThemeTokens\n    var isPreview: Bool = false",
    "expandedProp");

# 头部拖拽 overlay 条件化
replace_once(\$view,
    "            .contentShape(Rectangle())\n            .overlay(WindowDragHandle(onDragEnd: { actions.dragFinished() }))",
    "            .contentShape(Rectangle())\n            .overlay {\n                if !isPreview {\n                    WindowDragHandle(onDragEnd: { actions.dragFinished() })\n                }\n            }",
    "headerOverlay");

write_file("Apps/ToolboxAgent/Sources/PanelView.swift", $view);

# --- SelfTest 传入预览模式 ---
my $test = read_file("Apps/ToolboxAgent/Sources/SelfTest.swift");
replace_once(\$test,
    "                actions: PanelActions(),\n                solidBackground: solid",
    "                actions: PanelActions(),\n                solidBackground: solid,\n                isPreview: true",
    "previewFlag");
replace_once(\$test,
    "            BallView(theme: theme, actions: PanelActions())",
    "            BallView(theme: theme, actions: PanelActions(), isPreview: true)",
    "ballPreview");
write_file("Apps/ToolboxAgent/Sources/SelfTest.swift", $test);
