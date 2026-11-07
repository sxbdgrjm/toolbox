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

my $pc = read_file("Apps/ToolboxAgent/Sources/PanelController.swift");

# 1) 面板加 resize 状态
replace_once(\$pc,
    "    var onClick: (() -> Void)?\n\n    private var dragStartOrigin: NSPoint?\n    private var dragStartMouse: NSPoint?\n    private var isDragging = false",
    "    var onClick: (() -> Void)?\n    var resizeHitTest: ((NSPoint) -> Bool)?\n    var onResizeEnded: (() -> Void)?\n\n    private var dragStartOrigin: NSPoint?\n    private var dragStartMouse: NSPoint?\n    private var isDragging = false\n    private var isResizing = false\n    private var resizeStartWidth: CGFloat = 0\n    private var resizeStartMouseX: CGFloat = 0",
    "resizeProps");

# 2) sendEvent：mouseDown 记录 resize
replace_once(\$pc,
    "        case .leftMouseDown:\n            if dragHitTest?(event.locationInWindow) == true {\n                dragStartOrigin = frame.origin\n                dragStartMouse = NSEvent.mouseLocation\n                isDragging = false\n            }",
    "        case .leftMouseDown:\n            if dragHitTest?(event.locationInWindow) == true {\n                dragStartOrigin = frame.origin\n                dragStartMouse = NSEvent.mouseLocation\n                isDragging = false\n            } else if resizeHitTest?(event.locationInWindow) == true {\n                isResizing = true\n                resizeStartWidth = frame.width\n                resizeStartMouseX = NSEvent.mouseLocation.x\n            }",
    "resizeDown");

# 3) sendEvent：mouseDragged 先处理 resize
replace_once(\$pc,
    "        case .leftMouseDragged:\n            if let startOrigin = dragStartOrigin, let startMouse = dragStartMouse {",
    "        case .leftMouseDragged:\n            if isResizing {\n                let current = NSEvent.mouseLocation\n                var newWidth = resizeStartWidth + (current.x - resizeStartMouseX)\n                newWidth = min(max(newWidth, 300), 640)\n                setFrame(NSRect(x: frame.minX, y: frame.minY, width: newWidth, height: frame.height), display: true)\n                return\n            }\n            if let startOrigin = dragStartOrigin, let startMouse = dragStartMouse {",
    "resizeDrag");

# 4) sendEvent：mouseUp 结束 resize
replace_once(\$pc,
    "        case .leftMouseUp:\n            if dragStartOrigin != nil {",
    "        case .leftMouseUp:\n            if isResizing {\n                isResizing = false\n                onResizeEnded?()\n                return\n            }\n            if dragStartOrigin != nil {",
    "resizeUp");

# 5) 控制器注入 resize 回调 + becomeKey/quitEverything 接线
replace_once(\$pc,
    "        panel.onClick = { [weak self] in\n            guard let self else { return }\n            if self.model.isCollapsed { self.toggleForm() }\n        }\n\n        wireActions()",
    "        panel.onClick = { [weak self] in\n            guard let self else { return }\n            if self.model.isCollapsed { self.toggleForm() }\n        }\n        panel.resizeHitTest = { [weak self] point in\n            guard let self, !self.model.isCollapsed else { return false }\n            return point.x >= self.panel.frame.width - 12\n        }\n        panel.onResizeEnded = { [weak self] in\n            self?.persistPanelPosition()\n        }\n\n        wireActions()",
    "resizeWiring");

# 6) openMainApp 通知主 App 打开设置窗口
replace_once(\$pc,
    "    func openMainApp() {\n        hide()\n        let configuration = NSWorkspace.OpenConfiguration()",
    "    func openMainApp() {\n        hide()\n        DistributedNotificationCenter.default().post(\n            name: Notification.Name(SharedKeys.showSettingsNotification),\n            object: nil\n        )\n        let configuration = NSWorkspace.OpenConfiguration()",
    "openMainNotify");

# 7) 退出时连同主 App 一起退
replace_once(\$pc,
    "        actions.quit = { NSApp.terminate(nil) }",
    "        actions.quit = { [weak self] in self?.quitEverything() }\n        actions.becomeKey = { [weak self] in\n            guard let self, !self.model.isCollapsed else { return }\n            self.panel.makeKey()\n        }",
    "quitAndKey");

# 8) 增加 quitEverything 方法
replace_once(\$pc,
    "    // MARK: - 位置持久化",
    "    private func quitEverything() {\n        NSRunningApplication\n            .runningApplications(withBundleIdentifier: \"local.toolbox.main\")\n            .forEach { $0.terminate() }\n        NSApp.terminate(nil)\n    }\n\n    // MARK: - 位置持久化",
    "quitEverything");

# 9) 持久化/恢复宽度
replace_once(\$pc,
    "        defaults?.set(Double(panel.frame.origin.x), forKey: SharedKeys.originX)\n        defaults?.set(Double(panel.frame.origin.y), forKey: SharedKeys.originY)\n        defaults?.set(true, forKey: SharedKeys.hasOrigin)",
    "        defaults?.set(Double(panel.frame.origin.x), forKey: SharedKeys.originX)\n        defaults?.set(Double(panel.frame.origin.y), forKey: SharedKeys.originY)\n        defaults?.set(Double(panel.frame.width), forKey: SharedKeys.panelWidth)\n        defaults?.set(true, forKey: SharedKeys.hasOrigin)",
    "persistWidth");

replace_once(\$pc,
    "        let frame = NSRect(origin: point, size: panel.frame.size)\n        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {\n            panel.setFrameOrigin(point)\n        } else {\n            centerOnMainScreen()\n        }",
    "        var frame = NSRect(origin: point, size: panel.frame.size)\n        if !model.isCollapsed, defaults.double(forKey: SharedKeys.panelWidth) > 300 {\n            let savedWidth = CGFloat(defaults.double(forKey: SharedKeys.panelWidth))\n            frame.size.width = min(max(savedWidth, 300), 640)\n        }\n        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {\n            panel.setFrame(frame, display: false)\n        } else {\n            centerOnMainScreen()\n        }",
    "restoreWidth");

write_file("Apps/ToolboxAgent/Sources/PanelController.swift", $pc);
