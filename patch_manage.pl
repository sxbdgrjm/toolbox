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

# 1) Model：管理态 + 动作
my $models = read_file("Apps/ToolboxAgent/Sources/Models.swift");
replace_once(\$models,
    "    @Published var activeModule: ModuleKind?",
    "    @Published var activeModule: ModuleKind?\n    @Published var isManagingModules: Bool = false",
    "manageState");
replace_once(\$models,
    "    var becomeKey: () -> Void = {}",
    "    var becomeKey: () -> Void = {}\n    var setModuleEnabled: (ModuleKind, Bool) -> Void = { _, _ in }",
    "setModuleAction");
write_file("Apps/ToolboxAgent/Sources/Models.swift", $models);

# 2) Controller：写入开关并广播
my $pc = read_file("Apps/ToolboxAgent/Sources/PanelController.swift");
replace_once(\$pc,
    "    // MARK: - 模块开关\n\n    func reloadModules() {",
    "    // MARK: - 模块开关\n\n    func setModuleEnabled(_ kind: ModuleKind, _ enabled: Bool) {\n        defaults?.set(enabled, forKey: SharedKeys.moduleEnabledKey(kind.moduleID))\n        reloadModules()\n        DistributedNotificationCenter.default().post(\n            name: Notification.Name(SharedKeys.modulesChangedNotification),\n            object: nil\n        )\n    }\n\n    func reloadModules() {",
    "setModuleMethod");
replace_once(\$pc,
    "        actions.becomeKey = { [weak self] in\n            guard let self, !self.model.isCollapsed else { return }\n            self.panel.makeKey()\n        }",
    "        actions.becomeKey = { [weak self] in\n            guard let self, !self.model.isCollapsed else { return }\n            self.panel.makeKey()\n        }\n        actions.setModuleEnabled = { [weak self] kind, enabled in\n            self?.setModuleEnabled(kind, enabled)\n        }",
    "wireSetModule");
write_file("Apps/ToolboxAgent/Sources/PanelController.swift", $pc);

# 3) PanelView
my $pv = read_file("Apps/ToolboxAgent/Sources/PanelView.swift");

replace_once(\$pv, <<'OLD', <<'NEW', "headerManage");
            pill("主题") { actions.cycleTheme() }
            pill("收起") { actions.toggleForm() }
OLD
            if model.activeModule == nil {
                pill(model.isManagingModules ? "完成" : "管理") {
                    withAnimation(.easeOut(duration: 0.15)) {
                        model.isManagingModules.toggle()
                    }
                }
            }
            pill("主题") { actions.cycleTheme() }
            pill("收起") { actions.toggleForm() }
NEW

replace_once(\$pv, <<'OLD', <<'NEW', "visibleModules");
        let visibleModules = ModuleKind.allCases.filter { model.isModuleEnabled($0) }
OLD
        let visibleModules = model.isManagingModules
            ? ModuleKind.allCases
            : ModuleKind.allCases.filter { model.isModuleEnabled($0) }
NEW

my $old_card = <<'OLD';
    private func moduleCard(_ module: ModuleKind) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                model.activeModule = module
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    iconTile(module.symbol, tint: module.tint, size: 30)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.tertiaryText)
                }
                Spacer(minLength: 0)
                Text(module.title)
                    .font(.system(size: 13, weight: .semibold, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                Text(module.homeSubtitle)
                    .font(.system(size: 10, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(theme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(theme.cardBorder, lineWidth: theme.cardBorderWidth)
            )
        }
        .buttonStyle(.plain)
        .help(module.title)
    }
OLD

my $new_card = <<'NEW';
    private func moduleCard(_ module: ModuleKind) -> some View {
        Button {
            if model.isManagingModules {
                actions.setModuleEnabled(module, !model.isModuleEnabled(module))
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    model.activeModule = module
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    iconTile(module.symbol, tint: module.tint, size: 30)
                    Spacer()
                    if model.isManagingModules {
                        Image(systemName: model.isModuleEnabled(module) ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(model.isModuleEnabled(module) ? theme.accent : theme.tertiaryText)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.tertiaryText)
                    }
                }
                Spacer(minLength: 0)
                Text(module.title)
                    .font(.system(size: 13, weight: .semibold, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                Text(module.homeSubtitle)
                    .font(.system(size: 10, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(theme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(theme.cardBorder, lineWidth: theme.cardBorderWidth)
            )
        }
        .buttonStyle(.plain)
        .opacity(model.isManagingModules && !model.isModuleEnabled(module) ? 0.55 : 1)
        .help(model.isManagingModules ? "点击开启 / 关闭该模块" : module.title)
    }
NEW
replace_once(\$pv, $old_card, $new_card, "moduleCard");

write_file("Apps/ToolboxAgent/Sources/PanelView.swift", $pv);
