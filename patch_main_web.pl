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

replace_once(\$m,
    "    @State private var aiReasoning = \"high\"",
    "    @State private var aiReasoning = \"high\"\n    @State private var aiWebSearch = false",
    "state");

replace_once(\$m, <<'OLD', <<'NEW', "toggleUI");
            HStack(spacing: 10) {
                Text("API Key")
OLD
            Toggle(isOn: $aiWebSearch) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("联网搜索（DeepSeek Search）")
                        .font(.system(size: 11, weight: .medium))
                    Text("开启后每条消息先检索网页；Search 约 ¥5/1000 次，建议搭配「低」推理等级。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            HStack(spacing: 10) {
                Text("API Key")
NEW

replace_once(\$m,
    "        defaults?.set(aiReasoning, forKey: \"ai.reasoning\")",
    "        defaults?.set(aiReasoning, forKey: \"ai.reasoning\")\n        defaults?.set(aiWebSearch, forKey: \"ai.webSearch\")",
    "save");

replace_once(\$m,
    "        aiReasoning = defaults?.string(forKey: \"ai.reasoning\") ?? \"high\"",
    "        aiReasoning = defaults?.string(forKey: \"ai.reasoning\") ?? \"high\"\n        aiWebSearch = defaults?.object(forKey: \"ai.webSearch\") as? Bool ?? false",
    "load");

write_file("Apps/ToolboxMain/Sources/ToolboxMainApp.swift", $m);
