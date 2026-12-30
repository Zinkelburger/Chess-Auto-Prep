#!/usr/bin/env python3
"""Each architecture rule fires on a small bad input and stays quiet on a good one."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import check_architecture

from check_architecture import (
    LIB,
    LONG_FUNCTION_LINES,
    TEST,
    check_classes,
    check_controls,
    check_functions,
    check_icons,
    check_imports,
    check_insets,
    check_isolates,
    check_members,
)


def class_findings(source: str) -> list[str]:
    findings: list[str] = []
    check_classes("a.dart", source, findings)
    return findings


class LayoutTest(unittest.TestCase):
    def test_retired_app_trees_cannot_return(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            (root / "lib/app").mkdir(parents=True)
            (root / "test/app").mkdir(parents=True)
            self.assertEqual(check_architecture.check_layout(root), [])
            (root / "lib/main_v2.dart").touch()
            (root / "test/v2").mkdir()
            (root / "lib/services").mkdir()
            self.assertEqual(len(check_architecture.check_layout(root)), 3)


class InsetsTest(unittest.TestCase):
    def findings(self, source: str, relative: str = "features/a.dart") -> list[str]:
        findings: list[str] = []
        check_insets(relative, source, findings)
        return findings

    def test_named_values_and_zero_pass(self):
        self.assertEqual(self.findings("EdgeInsets.fromLTRB(Space.m, 0, Space.xs, 0.0)"), [])
        self.assertEqual(self.findings("EdgeInsets.zero"), [])

    def test_a_number_fails(self):
        self.assertEqual(len(self.findings("EdgeInsets.all(3)")), 1)
        self.assertEqual(len(self.findings("EdgeInsetsDirectional.only(start: 1.5)")), 1)

    def test_arithmetic_on_a_name_fails(self):
        self.assertEqual(len(self.findings("EdgeInsets.all(Space.s / 2)")), 1)

    def test_a_call_over_several_lines_is_read_whole(self):
        findings = self.findings("\nEdgeInsets.symmetric(\n  horizontal: Space.xs,\n  vertical: 3,\n)")
        self.assertEqual(findings, ["lib/features/a.dart:2: number in EdgeInsets (use Space or a token in ui/theme.dart)"])

    def test_names_with_digits_comments_and_strings_pass(self):
        self.assertEqual(self.findings("EdgeInsets.all(gap2) // EdgeInsets.all(3)"), [])
        self.assertEqual(self.findings("'EdgeInsets.all(3)'"), [])

    def test_the_theme_may_write_numbers(self):
        self.assertEqual(self.findings("EdgeInsets.all(3)", "ui/theme.dart"), [])


class IconsTest(unittest.TestCase):
    def test_only_the_icon_file_names_material_icons(self):
        findings: list[str] = []
        check_icons("ui/app_icons.dart", ["  static const add = Icons.add;"], findings)
        self.assertEqual(findings, [])
        check_icons("features/a.dart", ["Icon(AppIcons.add)", "// Icons.add in a comment"], findings)
        self.assertEqual(findings, [])
        check_icons("features/a.dart", ["const Icon(Icons.add)"], findings)
        self.assertEqual(len(findings), 1)


class ControlsTest(unittest.TestCase):
    def test_raw_material_controls_stay_in_ui(self):
        findings: list[str] = []
        check_controls("ui/form_dialog.dart", ["return AlertDialog("], findings)
        check_controls("features/a.dart", ["ToolButton(", "// IconButton( in a comment"], findings)
        self.assertEqual(findings, [])
        check_controls("features/a.dart", ["IconButton(", "SegmentedButton<int>("], findings)
        self.assertEqual(len(findings), 2)

    def test_an_allowed_file_may_build_only_its_own_exception(self):
        findings: list[str] = []
        check_controls("features/bughouse/pocket.dart", ["child: IconButton("], findings)
        self.assertEqual(findings, [])
        check_controls("features/bughouse/pocket.dart", ["AlertDialog("], findings)
        self.assertEqual(len(findings), 1)


class ImportsTest(unittest.TestCase):
    def findings(self, path: str, target: str) -> list[str]:
        findings: list[str] = []
        check_imports(LIB / path, [f"import '{target}';"], findings)
        return findings

    def test_one_mode_may_not_import_another(self):
        found = self.findings("features/study/panel.dart", "../library/library.dart")
        self.assertEqual(len(found), 1)
        self.assertIn("feature study imports feature library", found[0])

    def test_a_mode_may_import_its_own_folder_and_the_workspace(self):
        self.assertFalse(self.findings("features/study/panel.dart", "studies.dart"))
        self.assertFalse(self.findings("features/study/panel.dart", "../../workspace/board.dart"))

    def test_package_imports_obey_the_same_architecture(self):
        self.assertTrue(self.findings("chess/model.dart", "package:chess_auto_prep/storage/settings.dart"))
        self.assertTrue(self.findings("features/study/panel.dart", "package:chess_auto_prep/features/library/library.dart"))
        self.assertFalse(self.findings("features/study/panel.dart", "package:chess_auto_prep/workspace/document_session.dart"))

    def test_net_may_listen_on_a_socket_but_ui_may_not(self):
        self.assertFalse(self.findings("net/login.dart", "dart:io"))
        self.assertTrue(self.findings("ui/theme.dart", "dart:io"))


LISTENING = """
class _PaneState extends State<Pane> {{
  @override
  void initState() {{
    super.initState();
    widget.session.addListener(_changed);
  }}
{extra}
}}
"""


class ListeningTest(unittest.TestCase):
    def test_listening_to_the_widget_without_following_it_fails(self):
        found = class_findings(LISTENING.format(extra=""))
        self.assertEqual(len(found), 1)
        self.assertIn("_PaneState listens to widget", found[0])

    def test_a_cascade_is_listening_too(self):
        source = LISTENING.format(extra="").replace(
            "widget.session.addListener", "_heard = widget.changes\n      ..addListener"
        )
        self.assertTrue(class_findings(source))

    def test_did_update_widget_or_listening_state_passes(self):
        update = "  @override\n  void didUpdateWidget(Pane old) { super.didUpdateWidget(old); }"
        self.assertFalse(class_findings(LISTENING.format(extra=update)))
        mixin = LISTENING.format(extra="").replace(
            "State<Pane> {", "State<Pane> with ListeningState<Pane> {"
        )
        self.assertFalse(class_findings(mixin))

    def test_braces_in_strings_and_comments_do_not_end_the_class(self):
        noise = "  // }\n  final _s = '${x.map((y) { return y; })} }';\n"
        source = LISTENING.format(extra="").replace("{\n  @override", "{\n" + noise + "  @override", 1)
        self.assertTrue(class_findings(source))


def member_warnings(source: str) -> list[str]:
    warnings: list[str] = []
    check_members("lib/chess/x.dart", source, warnings)
    return warnings


class FunctionsTest(unittest.TestCase):
    body = "    work();\n" * LONG_FUNCTION_LINES

    def test_a_long_function_warns(self):
        warnings = member_warnings("void long() {\n" + self.body + "}\n")
        self.assertEqual(len(warnings), 1)
        self.assertIn(f":1: function is {LONG_FUNCTION_LINES + 2} lines", warnings[0])

    def test_a_long_arrow_body_in_a_class_warns(self):
        source = "class A {\n  @override\n  Widget build(BuildContext c) => Column(\n" + self.body + "  );\n}\n"
        warnings = member_warnings(source)
        self.assertEqual(len(warnings), 1)
        self.assertIn(":3: function is", warnings[0])

    def test_a_signature_over_several_lines_is_measured(self):
        source = "class A {\n  Future<void> run({\n    required int a,\n  }) async {\n" + self.body + "  }\n}\n"
        self.assertEqual(len(member_warnings(source)), 1)

    def test_a_long_getter_warns(self):
        self.assertEqual(len(member_warnings("List<int> get all => [\n" + "  1,\n" * LONG_FUNCTION_LINES + "];\n")), 1)

    def test_a_long_value_is_not_a_function(self):
        table = "const table = {\n" + "  'a': 1,\n" * LONG_FUNCTION_LINES + "};\n"
        field = "class A {\n  final rows = [\n" + "    Row(),\n" * LONG_FUNCTION_LINES + "  ];\n}\n"
        self.assertFalse(member_warnings(table))
        self.assertFalse(member_warnings(field))

    def test_a_composition_root_may_say_why_it_is_long(self):
        source = "class A {\n  // long: lists every part\n  factory A.real() => A(\n" + self.body + "  );\n}\n"
        self.assertFalse(member_warnings(source))
        self.assertTrue(member_warnings(source.replace("// long: lists every part", "// long:")))

    def test_a_short_function_in_an_enum_passes(self):
        self.assertFalse(member_warnings("enum E {\n  a, b;\n  bool get first => this == a;\n}\n"))

    def test_a_long_group_is_a_list_of_cases_but_its_tests_are_checked(self):
        body = ["    work();"] * LONG_FUNCTION_LINES
        lines = ["  group('g', () {"] + ["    test('t', () {"] + body + ["    });"] + ["  });"]
        warnings: list[str] = []
        check_functions(TEST / "x_test.dart", lines, warnings)
        self.assertEqual(len(warnings), 1)
        self.assertIn(":2: function is", warnings[0])


class PartsTest(unittest.TestCase):
    def check(self, child: str, owner: str = "part 'worker.dart';\nclass Owner {}"):
        """(findings, warnings) of an owner and its part."""
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            folder = root / "lib/workspace"
            folder.mkdir(parents=True)
            (folder / "owner.dart").write_text(owner)
            (folder / "worker.dart").write_text(child)
            with patch.multiple(check_architecture, REPO=root, LIB=root / "lib", TEST=root / "test"):
                findings: list[str] = []
                warnings: list[str] = []
                for path in folder.glob("*.dart"):
                    check_architecture.check_file(path, findings, warnings)
                return findings, warnings

    def findings(self, *sources: str) -> list[str]:
        return self.check(*sources)[0]

    def test_complete_collaborator_classes_are_allowed(self):
        self.assertFalse(self.findings("part of 'owner.dart';\nfinal class Worker { void run() {} }"))

    def test_part_cannot_hide_extension_methods_of_owner(self):
        self.assertTrue(self.findings("part of 'owner.dart';\nextension Work on Owner { void run() {} }"))

    def test_part_cannot_hide_owner_mixin_or_top_level_methods(self):
        for fragment in ["mixin Work { void run() {} }", "void run() {}"]:
            self.assertTrue(self.findings("part of 'owner.dart';\n" + fragment))

    def test_part_must_name_owner_in_same_directory(self):
        self.assertTrue(self.findings("part of '../owner.dart';\nclass Worker {}"))
        self.assertTrue(self.findings("part of other;\nclass Worker {}"))

    def test_size_warns_and_never_fails(self):
        child = "part of 'owner.dart';\nclass Worker {\n  void run() {\n" + "    work();\n" * 1001 + "  }\n}"
        findings, warnings = self.check(child)
        self.assertEqual(findings, [])
        self.assertTrue(any("lines (over 1000)" in w for w in warnings))
        self.assertTrue(any("function is" in w for w in warnings))


class IsolatesTest(unittest.TestCase):
    def findings(self, source: str) -> list[str]:
        findings: list[str] = []
        check_isolates("a.dart", source, findings)
        return findings

    def test_isolate_run_in_an_instance_member_fails(self):
        method = "class Owner {\n  Future<int> count(String t) async {\n    return Isolate.run(() => t.length);\n  }\n}"
        found = self.findings(method)
        self.assertEqual(len(found), 1)
        self.assertTrue(found[0].startswith("a.dart:3: Isolate.run"))
        arrow = "final class Owner extends ChangeNotifier {\n  @override\n  Future<int> count(String t) => Isolate.run<int>(work);\n}"
        self.assertEqual(len(self.findings(arrow)), 1)
        extension = "extension on Owner {\n  Future<int> count() => Isolate.run(() => 1);\n}"
        self.assertEqual(len(self.findings(extension)), 1)

    def test_a_function_for_sqlite_to_call_fails(self):
        call = "void ask(Database db) {\n  db.createFunction(functionName: 'keeps', function: keeps);\n}"
        found = self.findings(call)
        self.assertEqual(len(found), 1)
        self.assertTrue(found[0].startswith("a.dart:2: a Dart function"))
        self.assertEqual(self.findings("void ask(Database db) => db.select('createFunction(');"), [])

    def test_top_level_static_and_text_pass(self):
        self.assertEqual(self.findings("Future<int> count(String t) => Isolate.run(() => t.length);"), [])
        static = "class Maia {\n  @visibleForTesting\n  static Future<int> load() => Isolate.run(() => 1);\n}"
        self.assertEqual(self.findings(static), [])
        quoted = "class Owner {\n  // Isolate.run(() => 1) is not used here.\n  String why() => 'Isolate.run(';\n}"
        self.assertEqual(self.findings(quoted), [])


if __name__ == "__main__":
    unittest.main()
