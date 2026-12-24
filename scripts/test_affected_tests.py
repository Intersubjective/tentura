"""Import-graph test selection (scripts/affected_tests.py): a test is selected
exactly when a changed file reaches it through imports, and every input the
graph cannot see follows the rule its docstring states. Also checks the
Alloy affected-test wrapper. Runs in the lints shard."""

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

if __package__:
    from .affected_tests import Graph, _schema_changes, _sdl_definitions, _sdl_members, select
else:
    from affected_tests import Graph, _schema_changes, _sdl_definitions, _sdl_members, select

REPO = Path(__file__).resolve().parent.parent
SCRIPT = REPO / "scripts" / "affected_tests.py"

CLIENT = "packages/client"
SERVER = "packages/server"


class AlloyAffectedWrapperTest(unittest.TestCase):
    def test_reports_both_profile_statuses_and_fails_if_either_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            scripts = Path(directory) / "scripts"
            scripts.mkdir()
            wrapper = scripts / "run-alloy-affected-checks.sh"
            shutil.copyfile(REPO / "scripts" / wrapper.name, wrapper)
            runner = scripts / "run_tests.sh"
            runner.write_text(
                '#!/usr/bin/env bash\n'
                '[[ "$AFFECTED_FULL" == 1 ]] || exit 98\n'
                'case "$1" in\n'
                '  server-affected) exit "$SERVER_RESULT" ;;\n'
                '  client-affected) exit "$CLIENT_RESULT" ;;\n'
                '  *) exit 99 ;;\n'
                'esac\n',
            )
            runner.chmod(0o755)

            for server, client in ((0, 0), (7, 0), (0, 9), (7, 9)):
                with self.subTest(server=server, client=client):
                    result = subprocess.run(
                        ["bash", str(wrapper)],
                        cwd=directory,
                        env={**os.environ, "SERVER_RESULT": str(server), "CLIENT_RESULT": str(client)},
                        capture_output=True,
                        text=True,
                        timeout=10,
                    )
                    self.assertEqual(
                        result.stdout,
                        f"server-affected exit {server}\nclient-affected exit {client}\n",
                    )
                    self.assertEqual(result.stderr, "")
                    self.assertEqual(result.returncode, int(server != 0 or client != 0))


ARB = {"@@locale": "en", "greeting": "Hi", "farewell": "Bye", "@farewell": {}}

# A small workspace: client lib a <- b <- c with tests on each; l10n users,
# an ARB reader, GraphQL documents around a serializers hub, a fixture, a
# repo-files test, source readers, hook/ and web/ files; a server pg test and
# a migration.
FILES = {
    f"{CLIENT}/lib/a.dart": "class A {}\n",
    f"{CLIENT}/lib/b.dart": "import 'package:tentura/a.dart';\n",
    f"{CLIENT}/lib/c.dart": "export 'b.dart';\n",
    f"{CLIENT}/lib/web.dart": "import 'stub.dart' if (dart.library.js_interop) 'js.dart';\n",
    f"{CLIENT}/lib/js.dart": "",
    f"{CLIENT}/lib/stub.dart": "",
    # l10n: the generated L10n is imported by both widgets; each names a key.
    f"{CLIENT}/lib/ui/l10n/l10n.dart": "abstract class L10n { String get greeting; String get farewell; }\n",
    f"{CLIENT}/lib/hello.dart": "import 'ui/l10n/l10n.dart';\nString f(L10n l) => l.greeting;\n",
    f"{CLIENT}/lib/bye.dart": "import 'ui/l10n/l10n.dart';\nString f(L10n l) => l.farewell;\n",
    f"{CLIENT}/l10n/app_en.arb": json.dumps(ARB),
    f"{CLIENT}/test/hello_test.dart": "import 'package:tentura/hello.dart';\n",
    f"{CLIENT}/test/bye_test.dart": "import 'package:tentura/bye.dart';\n",
    f"{CLIENT}/test/support/arb_keys.dart": "final arb = File('l10n/app_en.arb');\n",
    f"{CLIENT}/test/arb_contract_test.dart": "import 'support/arb_keys.dart';\n",
    f"{CLIENT}/test/fake_l10n_test.dart": "class _L extends L10n {}\n",
    # GraphQL: two documents, their generated files and the serializers hub.
    f"{CLIENT}/lib/feat/q.graphql": "query Q { x }\n",
    f"{CLIENT}/lib/feat/_g/q.req.gql.dart": "import '../../data/gql/_g/serializers.gql.dart';\n",
    f"{CLIENT}/lib/feat/repo.dart": "import '_g/q.req.gql.dart';\n",
    f"{CLIENT}/lib/other/r.graphql": "query R { y }\n",
    f"{CLIENT}/lib/other/_g/r.req.gql.dart": "import '../../data/gql/_g/serializers.gql.dart';\n",
    f"{CLIENT}/lib/other/repo2.dart": "import '_g/r.req.gql.dart';\n",
    f"{CLIENT}/lib/data/gql/_g/serializers.gql.dart": (
        "import '../custom_serializer.dart';\n"
        "import '../../../feat/_g/q.req.gql.dart';\n"
        "import '../../../other/_g/r.req.gql.dart';\n"
    ),
    f"{CLIENT}/lib/data/gql/custom_serializer.dart": "",
    f"{CLIENT}/lib/data/gql/client.dart": "import '_g/serializers.gql.dart';\n",
    f"{CLIENT}/test/repo_test.dart": "import 'package:tentura/feat/repo.dart';\n",
    f"{CLIENT}/test/repo2_test.dart": "import 'package:tentura/other/repo2.dart';\n",
    f"{CLIENT}/test/gql_client_test.dart": "import 'package:tentura/data/gql/client.dart';\n",
    # Plain graph cases.
    f"{CLIENT}/test/a_test.dart": "import 'package:tentura/a.dart';\n",
    f"{CLIENT}/test/c_test.dart": "import 'package:tentura/c.dart';\n",
    f"{CLIENT}/test/js_test.dart": "import 'package:tentura/web.dart';\n",
    f"{CLIENT}/test/fixture_test.dart": "final f = 'data/sample.json';\n",
    f"{CLIENT}/test/data/sample.json": "{}\n",
    f"{CLIENT}/test/docs_test.dart": "@Tags(['repo-files'])\nlibrary;\n",
    f"{CLIENT}/test/helper.dart": "import 'package:tentura/a.dart';\n",
    f"{CLIENT}/test/via_helper_test.dart": "import 'helper.dart';\n",
    f"{CLIENT}/test/root_test.dart": "import 'package:tentura_root/shared.dart';\n",
    "lib/shared.dart": "",
    # Source readers: one by place (no path: every change), one reading all
    # of lib/, one reading lib/feat/ only; a dart:io read of a fixture alone
    # is not one.
    f"{CLIENT}/test/architecture/layering_test.dart": "void main() {}\n",
    f"{CLIENT}/test/scan_test.dart": (
        "import 'dart:io';\nfinal files = Directory('lib').listSync();\n"
    ),
    f"{CLIENT}/test/feat_scan_test.dart": (
        "import 'dart:io';\nfinal d = Directory('${root}/lib/feat/$name');\n"
    ),
    f"{CLIENT}/test/fixture_io_test.dart": "import 'dart:io';\nfinal f = File('data/x.json');\n",
    # GraphQL schema and a test reading a document by name.
    f"{CLIENT}/lib/data/gql/schema.graphql": "type Query { x: Int }\n",
    f"{CLIENT}/test/q_doc_test.dart": "final doc = 'q.graphql';\n",
    f"{CLIENT}/test/schema_doc_test.dart": "final doc = 'schema.graphql';\n",
    # Only a comment names the schema: not a reader of it.
    f"{CLIENT}/lib/data/gql/comment_only.dart": "/// Types as in `schema.graphql`.\n",
    f"{CLIENT}/test/comment_only_test.dart": "import 'package:tentura/data/gql/comment_only.dart';\n",
    # Ferry output for SCHEMA below, one group per document: input / enum
    # classes in the schema hub; data classes set the typename and have the
    # selected fields (or their aliases) as getters; .ast files name fields,
    # variable types, inline object fields and enum values; build.yaml
    # overrides Upload and timestamptz.
    f"{CLIENT}/build.yaml": (
        "targets:\n  $default:\n    builders:\n      ferry_generator|graphql_builder:\n"
        "        options:\n          type_overrides:\n"
        "            # a comment\n"
        "            Upload:\n              name: MyUpload\n"
        "              import: 'package:tentura/my_upload.dart'\n"
        "            timestamptz:\n              name: DateTime\n"
        "      other_builder:\n        options:\n          name: x\n"
    ),
    f"{CLIENT}/lib/data/gql/_g/schema.schema.gql.dart": (
        "import 'serializers.gql.dart';\npart 'schema.schema.gql.g.dart';\n"
        "class GColor {}\nclass GUserInput {}\nclass GUserFilter {}\nclass GOrder {}\n"
    ),
    f"{CLIENT}/lib/data/gql/_g/schema.schema.gql.g.dart": "part of 'schema.schema.gql.dart';\n",
    # The AST of the whole schema: regenerated by any schema change.
    f"{CLIENT}/lib/data/gql/_g/schema.ast.gql.dart": "const document = DocumentNode();\n",
    f"{CLIENT}/test/schema_ast_test.dart": "import 'package:tentura/data/gql/_g/schema.ast.gql.dart';\n",
    **{
        f"{CLIENT}/lib/{stem}/_g/{stem}.{suffix}.gql.dart": (
            "import '../../data/gql/_g/schema.schema.gql.dart' as _i2;\n" + body
        )
        for stem, suffix, body in [
            ("users", "data", "abstract class GUsersData_users {\n"
             "  static void _initializeBuilder(b) => b..G__typename = 'User';\n"
             "  String get name;\n  _i2.GColor get color;\n}\n"),
            ("users", "var", "abstract class GUsersVars { _i2.GUserInput get input; }\n"),
            ("users", "ast", "const users = NamedTypeNode(name: _i1.NameNode(value: 'UserInput'));\n"),
            ("posts", "data", "abstract class GPostsData_posts {\n"
             "  static void _initializeBuilder(b) => b..G__typename = 'Post';\n"
             "  String get name;\n}\n"),
            # `excerpt: body`: the getter has the alias, the .ast the field.
            ("aliased", "data", "abstract class GAliasedData_posts {\n"
             "  static void _initializeBuilder(b) => b..G__typename = 'Post';\n"
             "  String get excerpt;\n}\n"),
            ("aliased", "ast", "const f = FieldNode(name: NameNode(value: 'body'), "
             "alias: NameNode(value: 'excerpt'));\n"),
            ("upload", "var", "abstract class GUploadVars { _i3.MyUpload get file; }\n"),
            ("upload", "ast", "const v = NamedTypeNode(name: NameNode(value: 'Upload'));\n"),
            ("dated", "data", "abstract class GDatedData_events {\n"
             "  static void _initializeBuilder(b) => b..G__typename = 'Event';\n"
             "  DateTime get at;\n}\n"),
            # `filtered(where: {name: {_eq: "x"}}, order: DESC)`: inline only.
            ("inline", "data", "abstract class GInlineData {\n"
             "  static void _initializeBuilder(b) => b..G__typename = 'Query';\n"
             "  BuiltList<String> get filtered;\n}\n"),
            # An argument named like the enum is not a use of it.
            ("inline", "ast", "const w = ObjectFieldNode(name: NameNode(value: 'name'));\n"
             "const a = ArgumentNode(name: NameNode(value: 'Order'));\n"
             "const o = EnumValueNode(name: NameNode(value: 'DESC'));\n"),
        ]
    },
    f"{CLIENT}/test/users_test.dart": "import 'package:tentura/users/_g/users.data.gql.dart';\n",
    f"{CLIENT}/test/user_vars_test.dart": "import 'package:tentura/users/_g/users.var.gql.dart';\n",
    f"{CLIENT}/test/posts_test.dart": "import 'package:tentura/posts/_g/posts.data.gql.dart';\n",
    f"{CLIENT}/test/aliased_test.dart": "import 'package:tentura/aliased/_g/aliased.data.gql.dart';\n",
    f"{CLIENT}/test/upload_test.dart": "import 'package:tentura/upload/_g/upload.var.gql.dart';\n",
    f"{CLIENT}/test/dated_test.dart": "import 'package:tentura/dated/_g/dated.data.gql.dart';\n",
    f"{CLIENT}/test/inline_test.dart": "import 'package:tentura/inline/_g/inline.data.gql.dart';\n",
    # A reader names the package's lib/feat2/ but also another package's
    # path and a temp dir: only lib/feat2 scopes it.
    f"{CLIENT}/test/mixed_reader_test.dart": (
        "import 'dart:io';\nfinal a = Directory('lib/feat2');\n"
        "final b = File('packages/server/test/a_test.dart');\n"
        "final c = Directory('${scratch.path}/bin');\n"
    ),
    # hook/ is source too; web/ files are read by what names them.
    f"{CLIENT}/hook/build/version.dart": "import 'manifest_name.dart';\n",
    f"{CLIENT}/hook/build/manifest_name.dart": "const name = 'manifest.json';\n",
    f"{CLIENT}/test/hook/version_test.dart": "import '../../hook/build/version.dart';\n",
    f"{CLIENT}/web/manifest.json": "{}\n",
    f"{CLIENT}/web/index.html": "<html></html>\n",
    f"{SERVER}/lib/data/database/migration/m0001.dart": "",
    f"{SERVER}/lib/s.dart": "",
    f"{SERVER}/test/s_test.dart": "import 'package:tentura_server/s.dart';\n",
    f"{SERVER}/test/pg_test.dart": "@Tags(['pg'])\nlibrary;\n",
    f"{SERVER}/test/_bundle/bundle_0_test.dart": (
        "import '../s_test.dart' as t0;\n"
        "import '../pg_test.dart' as t1;\n"
        "void main() { t0.main(); t1.main(); }\n"
    ),
    # Migrations: a routine reading the widget table, code naming the table
    # in Drift's spelling, code calling the routine.
    f"{SERVER}/lib/data/database/migration/m0002.dart": (
        "final m0002 = Migration('0002', [\n  r" + "'" * 3 + "\n"
        "CREATE FUNCTION public.widget_count() RETURNS int LANGUAGE sql\n"
        "  AS $$ SELECT count(*)::int FROM public.widget $$\n" + "'" * 3 + "\n]);\n"
    ),
    # A trigger function calling a plain routine (m0271's write guards).
    f"{SERVER}/lib/data/database/migration/m0004.dart": (
        "final m0004 = Migration('0004', [\n  r" + "'" * 3 + "\n"
        "CREATE FUNCTION public.gadget_guard() RETURNS trigger LANGUAGE plpgsql\n"
        "  AS $$ BEGIN PERFORM public.gadget_allowed(); RETURN NEW; END $$\n" + "'" * 3 + "\n]);\n"
    ),
    f"{SERVER}/lib/data/database/table/widgets.dart": "class Widgets extends Table {}\n",
    f"{SERVER}/lib/data/repository/widget_repository.dart": "final rows = db.widgets;\n",
    f"{SERVER}/lib/data/repository/count_repository.dart": "const q = 'SELECT widget_count()';\n",
    f"{SERVER}/test/widget_repo_pg_test.dart": (
        "@Tags(['pg'])\nlibrary;\nimport 'package:tentura_server/data/repository/widget_repository.dart';\n"
    ),
    f"{SERVER}/test/count_pg_test.dart": (
        "@Tags(['pg'])\nlibrary;\nimport 'package:tentura_server/data/repository/count_repository.dart';\n"
    ),
    f"{SERVER}/test/gadget_pg_test.dart": "@Tags(['pg'])\nlibrary;\nconst t = 'gadget';\n",
    f"{SERVER}/test/widget_unit_test.dart": (
        "import 'package:tentura_server/data/repository/widget_repository.dart';\n"
    ),
    f"{SERVER}/test/m0003_shape_test.dart": "const name = 'm0003';\n",
    f"{SERVER}/test/migration_registry_test.dart": (
        "import 'package:tentura_server/data/database/migration/_migrations.dart';\n"
    ),
}

TRIPLE = "'" * 3
L10N_ALWAYS = ["arb_contract_test.dart", "fake_l10n_test.dart"]
# Selected with every Dart change under the client's lib/ (layering_test with
# every Dart change of the client).
READERS = ["layering_test.dart", "scan_test.dart"]


def with_readers(*names):
    return sorted([*names, *READERS])


SCHEMA = '''schema { query: Query }

"""A person."""
type User {
  "Display name"
  name: String
  color: Color
  posts(
    """Most recent first"""
    limit: Int
  ): [Post!]
}

type Post {
  name: String @deprecated(reason: "old")
  body: String
}

type Event {
  at: timestamptz
}

interface Node {
  id: ID
}

scalar timestamptz

enum Color {
  RED
  GREEN
}

enum Order {
  ASC
  DESC
}

input UserInput {
  name: String = "a"
}

input UserFilter {
  name: String
}

input Upload {
  path: String
}

type Query {
  users: [User!]
  posts: [Post!]
  events: [Event!]
  filtered(where: UserFilter, order: Order): [String!]
}

type Mutation {
  upload(file: Upload): Boolean
}
'''

# Selected by every schema change: they name schema.graphql, or read lib/.
SCHEMA_ALWAYS = ["schema_ast_test.dart", "schema_doc_test.dart"]
# What a schema change no definition owns selects: every Ferry file's users.
EVERY_FERRY_USER = [
    "aliased_test.dart", "dated_test.dart", "gql_client_test.dart",
    "inline_test.dart", "posts_test.dart", "repo2_test.dart", "repo_test.dart",
    "upload_test.dart", "user_vars_test.dart", "users_test.dart",
]
# One operation group: a match seeds all its files.
USERS = ["user_vars_test.dart", "users_test.dart"]


def absent(_path: str):
    return None


class SyntheticTreeTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory()
        root = Path(cls._tmp.name)
        for path, text in FILES.items():
            (root / path).parent.mkdir(parents=True, exist_ok=True)
            (root / path).write_text(text)
        cls.graph = Graph(root)

    @classmethod
    def tearDownClass(cls):
        cls._tmp.cleanup()

    def sel(self, *changed, pkg=CLIENT, before=absent, after=absent):
        return select(self.graph, pkg, list(changed), before, after)

    def arb(self, new: dict, old: dict = ARB):
        path = f"{CLIENT}/l10n/app_en.arb"
        return self.sel(
            path,
            before=lambda _p: json.dumps(old),
            after=lambda _p: json.dumps(new),
        )

    def names(self, sel):
        return sorted(Path(t).name for t in sel.tests)

    def assert_whole(self, sel, pkg=CLIENT):
        self.assertTrue(sel.fallbacks)
        self.assertEqual(sel.tests, self.graph.tests(pkg))

    def test_transitive_imports_and_exports(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/lib/a.dart")),
            with_readers("a_test.dart", "c_test.dart", "via_helper_test.dart"),
        )

    def test_ci_bundles_are_excluded_from_affected_selection(self):
        targeted = self.sel(f"{SERVER}/lib/s.dart", pkg=SERVER)
        self.assertEqual(self.names(targeted), ["s_test.dart"])

    def test_ci_bundles_are_excluded_from_whole_package_selection(self):
        whole = self.sel("pubspec.lock", pkg=SERVER)
        self.assert_whole(whole, pkg=SERVER)
        self.assertIn(f"{SERVER}/test/s_test.dart", whole.tests)
        self.assertNotIn(f"{SERVER}/test/_bundle/bundle_0_test.dart", whole.tests)

    def test_unimported_change_selects_only_source_readers(self):
        sel = self.sel(f"{CLIENT}/lib/orphan.dart")
        self.assertEqual((self.names(sel), sel.fallbacks), (READERS, []))

    def test_source_readers_found_by_place_and_by_dart_io_reads(self):
        self.assertEqual(
            sorted(Path(f).name for f in self.graph.source_readers(CLIENT)),
            sorted(["feat_scan_test.dart", "mixed_reader_test.dart", *READERS]),
        )
        self.assertEqual(self.graph.source_readers(SERVER), frozenset())
        self.assertEqual(
            {Path(f).name: v for f, v in self.graph.reader_prefixes(CLIENT).items()},
            {
                "layering_test.dart": (),
                "scan_test.dart": ("lib",),
                "feat_scan_test.dart": ("lib/feat",),
                "mixed_reader_test.dart": ("lib/feat2",),
            },
        )

    def test_reader_scoped_only_by_package_relative_paths(self):  # F
        self.assertNotIn("mixed_reader_test.dart", self.names(self.sel(f"{CLIENT}/test/a_test.dart")))
        self.assertIn("mixed_reader_test.dart", self.names(self.sel(f"{CLIENT}/lib/feat2/y.dart")))
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            reader = f"{CLIENT}/test/architecture/foreign_test.dart"
            (root / reader).parent.mkdir(parents=True)
            (root / reader).write_text(
                "final a = 'packages/server/test/x_test.dart';\n"
                "final b = '${scratch.path}/bin';\nfinal c = '../lib/x.dart';\n"
            )
            self.assertEqual(Graph(root).reader_prefixes(CLIENT), {reader: ()})

    def test_source_reader_scoped_to_the_path_it_names(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/lib/feat/repo.dart")),
            with_readers("feat_scan_test.dart", "repo_test.dart"),
        )
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/test/helper.dart")),
            ["layering_test.dart", "via_helper_test.dart"],
        )

    def test_source_readers_not_selected_by_outside_or_non_source_changes(self):
        self.assertEqual(self.names(self.sel("lib/shared.dart")), ["docs_test.dart", "root_test.dart"])
        self.assertEqual(self.names(self.sel(f"{CLIENT}/test/data/sample.json")), ["fixture_test.dart"])

    def test_conditional_import_both_branches(self):
        for f in ("js.dart", "stub.dart"):
            self.assertEqual(self.names(self.sel(f"{CLIENT}/lib/{f}")), with_readers("js_test.dart"))

    def test_changed_test_selects_itself(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/test/a_test.dart")),
            ["a_test.dart", "layering_test.dart"],
        )

    def test_hook_dart_is_in_the_graph(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/hook/build/manifest_name.dart")),
            ["layering_test.dart", "version_test.dart"],
        )

    def test_generated_l10n_dart_change_reaches_every_user(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/lib/ui/l10n/l10n.dart")),
            with_readers("bye_test.dart", "hello_test.dart"),
        )

    def test_root_package_dart_reaches_client_and_adds_repo_files(self):
        self.assertEqual(
            self.names(self.sel("lib/shared.dart")), ["docs_test.dart", "root_test.dart"]
        )

    def test_arb_text_change_selects_the_key_users_and_arb_readers(self):
        self.assertEqual(
            self.names(self.arb({**ARB, "greeting": "Hello"})),
            sorted(["hello_test.dart", *L10N_ALWAYS]),
        )

    def test_arb_metadata_change_selects_the_key_users(self):
        self.assertEqual(
            self.names(self.arb({**ARB, "@farewell": {"description": "x"}})),
            sorted(["bye_test.dart", *L10N_ALWAYS]),
        )

    def test_arb_removed_key_selects_its_users(self):
        new = {k: v for k, v in ARB.items() if k != "greeting"}
        self.assertEqual(
            self.names(self.arb(new)), sorted(["hello_test.dart", *L10N_ALWAYS])
        )

    def test_arb_new_key_selects_only_arb_readers(self):
        self.assertEqual(self.names(self.arb({**ARB, "newKey": "New"})), L10N_ALWAYS)

    def test_arb_that_cannot_be_compared_selects_whole_package(self):
        path = f"{CLIENT}/l10n/app_en.arb"
        cases = {
            "invalid JSON": (lambda _p: json.dumps(ARB), lambda _p: "{"),
            "new locale": (absent, lambda _p: json.dumps(ARB)),
            "removed locale": (lambda _p: json.dumps(ARB), absent),
            "@@locale": (lambda _p: json.dumps(ARB), lambda _p: json.dumps({**ARB, "@@locale": "de"})),
        }
        for case, (before, after) in cases.items():
            with self.subTest(case=case):
                self.assert_whole(self.sel(path, before=before, after=after))

    def test_graphql_selects_its_document_users_not_through_serializers(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/lib/feat/q.graphql")),
            with_readers("feat_scan_test.dart", "q_doc_test.dart", "repo_test.dart"),
        )

    def schema(self, after: str, before: str = SCHEMA):
        return self.names(
            self.sel(
                f"{CLIENT}/lib/data/gql/schema.graphql",
                before=lambda _p: before,
                after=lambda _p: after,
            )
        )

    def schema_selects(self, after: str, *names: str):
        self.assertEqual(self.schema(after), with_readers(*SCHEMA_ALWAYS, *names))

    def test_schema_changed_field_selects_its_type_operations_only(self):
        self.schema_selects(SCHEMA.replace("  name: String\n  color", "  name: ID\n  color"), *USERS)
        self.schema_selects(SCHEMA.replace("  name: String @dep", "  name: ID @dep"), "posts_test.dart")

    def test_schema_aliased_field_matches_on_the_operation_group(self):  # B
        self.schema_selects(SCHEMA.replace("  body: String\n", "  body: ID\n"), "aliased_test.dart")

    def test_schema_added_field_changes_no_operation(self):
        # Ferry generates only the selected fields: no document selects a
        # field that did not exist, so only the schema's readers run.
        self.schema_selects(SCHEMA.replace("type Post {\n", "type Post {\n  extra: String\n"))

    def test_schema_header_change_is_a_whole_type_change(self):  # D
        self.schema_selects(
            SCHEMA.replace("type Post {", "type Post implements Node {"),
            "aliased_test.dart", "posts_test.dart",
        )
        self.schema_selects(
            SCHEMA.replace("type Event {", "type Event @key(fields: \"at\") {"), "dated_test.dart"
        )

    def test_schema_field_arguments_over_lines_are_one_field(self):
        # User.posts: selected by no data class.
        self.schema_selects(SCHEMA.replace("    limit: Int\n", "    limit: Int\n    offset: Int\n"))

    def test_schema_descriptions_and_comments_are_not_changes(self):
        self.schema_selects(
            SCHEMA.replace('"Display name"', '"Shown name"')
            .replace('"""A person."""', "# a person\n")
            .replace('"""Most recent first"""', '"""Newest first"""')
        )

    def test_schema_default_values_and_directive_strings_are_changes(self):  # E
        self.schema_selects(SCHEMA.replace('= "a"', '= "b"'), *USERS)
        self.schema_selects(SCHEMA.replace('reason: "old"', 'reason: "gone"'), "posts_test.dart")

    def test_schema_enum_value_selects_the_enum_users(self):
        self.schema_selects(SCHEMA.replace("  GREEN\n", "  GREEN\n  BLUE\n"), *USERS)

    def test_schema_input_type_selects_the_input_users(self):
        self.schema_selects(SCHEMA.replace("input UserInput {\n", "input UserInput {\n  age: Int\n"), *USERS)

    def test_schema_overridden_input_and_scalar_match_their_dart_type(self):  # C
        self.schema_selects(SCHEMA.replace("  path: String\n", "  path: ID\n"), "upload_test.dart")
        self.schema_selects(
            SCHEMA.replace("scalar timestamptz", 'scalar timestamptz @specifiedBy(url: "x")'),
            "dated_test.dart",
        )

    def test_schema_input_or_enum_used_only_inline_changes_no_generated_file(self):  # G
        # The .ast file is the document (fields, enum values: `name`,
        # `DESC`), no .var file has a variable of these types: nothing Dart
        # observes the change but the schema's readers.
        self.schema_selects(SCHEMA.replace("input UserFilter {\n  name: String", "input UserFilter {\n  name: ID"))
        self.schema_selects(SCHEMA.replace("  DESC\n", "  DESC\n  RANDOM\n"))

    def test_schema_change_nested_in_an_input_changes_the_outer_input(self):
        nested = SCHEMA.replace("input UserInput {\n", "input UserInput {\n  filter: UserFilter\n")
        self.assertEqual(
            self.schema(nested.replace("input UserFilter {\n  name: String", "input UserFilter {\n  name: ID"),
                        before=nested),
            with_readers(*SCHEMA_ALWAYS, *USERS),
        )

    def test_schema_change_no_definition_owns_selects_every_ferry_user(self):
        cases = {
            "schema block": SCHEMA.replace("{ query: Query }", "{ query: Query mutation: Mutation }"),
            "directive": SCHEMA + "directive @auth on FIELD_DEFINITION\n",
            "unparseable": "garbage\n" + SCHEMA,
        }
        for case, after in cases.items():
            with self.subTest(case=case):
                self.schema_selects(after, *EVERY_FERRY_USER)
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/lib/data/gql/schema.graphql")),
            with_readers(*SCHEMA_ALWAYS, *EVERY_FERRY_USER),
        )

    def test_schema_change_without_generated_files_selects_whole_package(self):  # A
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for path, text in {
                f"{CLIENT}/lib/data/gql/schema.graphql": SCHEMA,
                f"{CLIENT}/lib/data/repo.dart": "",
                f"{CLIENT}/test/repo_test.dart": "import 'package:tentura/data/repo.dart';\n",
            }.items():
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).write_text(text)
            graph = Graph(root)
            for after in (SCHEMA.replace("  GREEN\n", "  BLUE\n"), "garbage\n" + SCHEMA):
                with self.subTest(after=after[:10]):
                    sel = select(
                        graph, CLIENT, [f"{CLIENT}/lib/data/gql/schema.graphql"],
                        lambda _p: SCHEMA, lambda _p, a=after: a,
                    )
                    self.assertTrue(sel.fallbacks)
                    self.assertEqual(sel.tests, graph.tests(CLIENT))

    def test_a_comment_naming_a_file_does_not_read_it(self):
        self.assertNotIn("comment_only_test.dart", self.schema("garbage\n" + SCHEMA))

    def test_dart_change_under_serializers_still_goes_through_them(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/lib/data/gql/custom_serializer.dart")),
            with_readers(*EVERY_FERRY_USER),
        )

    def test_graphql_without_generated_files_selects_whole_package(self):
        self.assert_whole(self.sel(f"{CLIENT}/lib/feat/new.graphql"))

    def test_fixture_selects_the_tests_naming_it(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/test/data/sample.json")), ["fixture_test.dart"]
        )

    def test_unnamed_fixture_selects_whole_package(self):
        self.assert_whole(self.sel(f"{CLIENT}/test/data/orphan.json"))

    def test_test_config_selects_whole_package(self):
        for rel in (
            "test/flutter_test_config.dart",
            "dart_test.yaml",
            "build.yaml",
            "l10n.yaml",
            "analysis_options.yaml",
            "env/test.env",
        ):
            with self.subTest(rel=rel):
                self.assert_whole(self.sel(f"{CLIENT}/{rel}"))

    def test_other_non_dart_under_lib_or_assets_selects_whole_package(self):
        for rel in ("lib/data.json", "assets/x.svg", "integration_test/run.sh"):
            with self.subTest(rel=rel):
                self.assert_whole(self.sel(f"{CLIENT}/{rel}"))

    def test_pubspec_version_bump_alone_selects_nothing(self):
        sel = self.sel(
            f"{CLIENT}/pubspec.yaml",
            before=lambda _p: "name: tentura\nversion: 1.0.0+1\n",
            after=lambda _p: "name: tentura\nversion: 1.0.1+2\n",
        )
        self.assertEqual((sel.tests, sel.fallbacks), (set(), []))

    def test_pubspec_dependency_change_selects_whole_package(self):
        before = lambda _p: "dependencies:\n  intl: 0.19.0\n"  # noqa: E731
        after = lambda _p: "dependencies:\n  intl: 0.20.0\n"  # noqa: E731
        for path in (f"{CLIENT}/pubspec.yaml", "pubspec.yaml"):
            with self.subTest(path=path):
                self.assert_whole(self.sel(path, before=before, after=after))
        self.assert_whole(self.sel("pubspec.lock"))

    def test_outside_change_adds_repo_files_tests(self):
        self.assertEqual(self.names(self.sel("docs/x.md")), ["docs_test.dart"])
        self.assertEqual(self.names(self.sel(f"{SERVER}/lib/s.dart")), ["docs_test.dart"])

    def test_web_file_selects_what_names_it(self):
        self.assertEqual(
            self.names(self.sel(f"{CLIENT}/web/manifest.json")), ["version_test.dart"]
        )

    def test_unnamed_web_file_selects_whole_package(self):
        self.assert_whole(self.sel(f"{CLIENT}/web/index.html"))

    def test_other_unnamed_file_of_the_package_selects_nothing(self):
        sel = self.sel(f"{CLIENT}/README.md", f"{CLIENT}/android/app/x.xml")
        self.assertEqual((sel.tests, sel.fallbacks), (set(), []))

    PG_TESTS = [
        "count_pg_test.dart", "gadget_pg_test.dart", "pg_test.dart", "widget_repo_pg_test.dart",
    ]

    def migration(self, sql, name="m0003"):
        return self.sel(
            f"{SERVER}/lib/data/database/migration/{name}.dart",
            pkg=SERVER,
            before=absent,
            after=lambda _p: f"final {name} = Migration('x', [\n  {TRIPLE}\n{sql}\n{TRIPLE},\n]);\n",
        )

    def test_server_migration_without_sql_adds_every_pg_test(self):
        sel = self.sel(f"{SERVER}/lib/data/database/migration/m0001.dart", pkg=SERVER)
        self.assertEqual(self.names(sel), self.PG_TESTS)
        self.assertTrue(sel.notes)
        self.assertEqual(self.names(self.sel(f"{SERVER}/lib/s.dart", pkg=SERVER)), ["s_test.dart"])

    def test_server_migration_selects_pg_tests_reaching_its_objects(self):
        sel = self.migration("ALTER TABLE public.widget ADD COLUMN size int")
        # Drift's spelling (widgets), the routine reading the table (to a fixed
        # point) and the test naming the migration; not the unit test that
        # imports the same repository, not a pg test about another table.
        self.assertEqual(
            self.names(sel),
            ["count_pg_test.dart", "m0003_shape_test.dart", "widget_repo_pg_test.dart"],
        )
        self.assertEqual((sel.fallbacks, sel.notes), ([], []))

    def test_server_migration_it_cannot_attribute_adds_every_pg_test(self):
        sel = self.migration("DO $$ BEGIN PERFORM 1; END $$")
        self.assertEqual(self.names(sel), self.PG_TESTS)
        self.assertTrue(sel.notes)

    def test_server_trigger_function_adds_every_pg_test(self):
        # Its trigger isn't followed back to the table and no Dart code names
        # the function (m0281 notify_entity_change selected 5 of 509).
        sel = self.migration(
            "CREATE OR REPLACE FUNCTION public.widget_touch() RETURNS trigger\n"
            "LANGUAGE plpgsql AS $f$ BEGIN RETURN NEW; END $f$"
        )
        self.assertEqual(self.names(sel), self.PG_TESTS)
        self.assertTrue(sel.notes)

    def test_server_routine_called_by_a_trigger_function_adds_every_pg_test(self):
        # beacon_post_write_allowed is only called by m0271's trigger
        # functions: following the call stops at a trigger (selected 1 of 509).
        sel = self.migration(
            "CREATE OR REPLACE FUNCTION public.gadget_allowed() RETURNS boolean\n"
            "LANGUAGE sql AS $f$ SELECT true $f$"
        )
        self.assertEqual(self.names(sel), self.PG_TESTS)
        self.assertTrue(sel.notes)

    def test_server_one_line_sql_strings_are_read_beside_triple_quoted_ones(self):
        # m0267/m0271/m0276 mix 'ALTER ...' with r\'\'\'...\'\'\' statements.
        sel = self.sel(
            f"{SERVER}/lib/data/database/migration/m0003.dart",
            pkg=SERVER,
            before=absent,
            after=lambda _p: (
                "final m0003 = Migration('x', [\n"
                "  'ALTER TABLE public.widget ADD COLUMN size int',\n"
                f"  r{TRIPLE}CREATE INDEX g_idx ON public.gadget (a){TRIPLE},\n"
                "]);\n"
            ),
        )
        self.assertIn("widget_repo_pg_test.dart", self.names(sel))
        self.assertIn("gadget_pg_test.dart", self.names(sel))

    def test_server_migration_list_change_adds_its_order_guard(self):
        sel = self.sel(
            f"{SERVER}/lib/data/database/migration/_migrations.dart", pkg=SERVER
        )
        self.assertIn("migration_registry_test.dart", self.names(sel))


class SinceSnapshotTest(unittest.TestCase):
    """--since selects only what changed after a --snapshot (run_tests.sh's
    rerun after a green *-affected run)."""

    def git(self, *args):
        return subprocess.run(
            ["git", "-c", "user.email=t@t", "-c", "user.name=t", *args],
            cwd=self.repo, check=True, capture_output=True, text=True,
        ).stdout.strip()

    def cli(self, *args):
        return subprocess.run(
            [sys.executable, str(SCRIPT), *args, "--repo", str(self.repo)],
            cwd=self.repo, check=True, capture_output=True, text=True,
        ).stdout.split()

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="affected-since-")
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        for name in "ab":
            for path, text in {
                f"{CLIENT}/lib/{name}.dart": "library;\n",
                f"{CLIENT}/test/{name}_test.dart": f"import 'package:tentura/{name}.dart';\n",
            }.items():
                (self.repo / path).parent.mkdir(parents=True, exist_ok=True)
                (self.repo / path).write_text(text)
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("commit", "-qm", "base")

    def test_since_selects_only_changes_after_the_snapshot(self):
        (self.repo / CLIENT / "lib/a.dart").write_text("library; // a\n")
        snapshot = self.cli("--snapshot")[0]
        self.assertEqual(self.cli(CLIENT), ["test/a_test.dart"])
        # A new untracked file and an edit after the snapshot.
        (self.repo / CLIENT / "lib/b.dart").write_text("library; // b\n")
        (self.repo / CLIENT / "test/c_test.dart").write_text("library;\n")
        self.assertEqual(self.cli(CLIENT, "--since", snapshot), ["test/b_test.dart", "test/c_test.dart"])
        self.assertEqual(self.cli("--snapshot"), self.cli("--snapshot"))
        self.assertNotEqual(self.cli("--snapshot")[0], snapshot)
        # The real index is untouched: the new files stay untracked.
        self.assertIn("?? packages/client/test/c_test.dart", self.git("status", "--short"))

    def test_snapshot_sees_a_same_size_edit_made_as_the_index_was_written(self):
        # Only size and mtime count (no ctime / inode), so the edit below keeps
        # every stat field the index recorded for the file.
        self.git("config", "core.checkStat", "minimal")
        self.git("config", "core.trustctime", "false")
        source = self.repo / CLIENT / "lib/a.dart"
        source.write_text("library; // 1\n")
        # Older than the index write, so Git records the entry as is (an entry
        # as new as the index would be smudged to force a re-read).
        recorded = (source.stat().st_mtime_ns // 10**9 - 60) * 10**9
        os.utime(source, ns=(recorded, recorded))
        self.git("add", "-A")
        self.git("commit", "-qm", "one")
        # Same size and mtime, as if written in the second the index was: only
        # Git's racily-clean check (file mtime >= index mtime) re-reads it.
        source.write_text("library; // 2\n")
        os.utime(source, ns=(recorded, recorded))
        os.utime(self.repo / ".git/index", ns=(recorded, recorded))
        [snapshot] = self.cli("--snapshot")
        self.assertEqual(self.git("show", f"{snapshot}:{CLIENT}/lib/a.dart"), "library; // 2")

    def test_since_lists_both_paths_of_a_move(self):
        snapshot = self.cli("--snapshot")[0]
        # A test still importing the old path must be selected.
        (self.repo / CLIENT / "lib/a.dart").rename(self.repo / CLIENT / "lib/moved.dart")
        self.assertIn("test/a_test.dart", self.cli(CLIENT, "--since", snapshot))

    def test_snapshot_with_read_only_index_directory(self):
        git_dir = self.repo / ".git"
        index = git_dir / "index"
        original_index = index.read_bytes()
        git_dir.chmod(0o555)
        self.addCleanup(git_dir.chmod, 0o755)
        source = self.repo / CLIENT / "lib/a.dart"
        source.write_text("library; // before snapshot\n")

        [snapshot] = self.cli("--snapshot")

        self.assertEqual(
            self.git("show", f"{snapshot}:{CLIENT}/lib/a.dart"),
            "library; // before snapshot",
        )
        source.write_text("library; // after snapshot\n")
        self.assertEqual(self.cli(CLIENT, "--since", snapshot), ["test/a_test.dart"])
        self.assertEqual(index.read_bytes(), original_index)

    def test_snapshot_reuses_the_working_tree_when_git_metadata_is_read_only(self):
        git_dir = self.repo / ".git"
        index = git_dir / "index"
        original_index = index.read_bytes()
        source = self.repo / CLIENT / "lib/a.dart"
        source.write_text("library; // before snapshot\n")

        # Build the expected tree in a separate object database using Git.
        with tempfile.TemporaryDirectory(prefix="affected-expected-tree-") as directory:
            shutil.copytree(self.repo, directory, dirs_exist_ok=True)
            self.git("-C", directory, "add", "-A")
            expected_tree = self.git("-C", directory, "write-tree")
        blob = self.git("hash-object", str(source))
        lookup = subprocess.run(
            ["git", "cat-file", "--batch-check"],
            cwd=self.repo, input=f"{blob}\n", capture_output=True, text=True,
            check=True, timeout=10,
        )
        self.assertEqual(lookup.stdout, f"{blob} missing\n")

        mount = self.read_only_git_command(git_dir)

        def cli_stdout(*args):
            result = subprocess.run(
                [*mount, sys.executable, str(SCRIPT), *args, "--repo", str(self.repo)],
                cwd=self.repo, capture_output=True, text=True, timeout=10,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            return result.stdout

        snapshot = cli_stdout("--snapshot")
        self.assertEqual(snapshot, f"{expected_tree}\n")
        self.assertEqual(index.read_bytes(), original_index)
        since = (CLIENT, "--since", snapshot.rstrip("\n"))
        self.assertEqual(cli_stdout(*since), "")
        source.write_text("library; // after snapshot\n")
        self.assertEqual(cli_stdout(*since), "test/a_test.dart\n")
        self.assertEqual(index.read_bytes(), original_index)

    def read_only_git_command(self, git_dir):
        bwrap = shutil.which("bwrap")
        if bwrap:
            mount = [bwrap, "--die-with-parent", "--bind", "/", "/",
                     "--dev-bind", "/dev", "/dev",
                     "--ro-bind", str(git_dir), str(git_dir), "--"]
            probe = subprocess.run(
                [*mount, sys.executable, "-c",
                 "import os, sys; sys.exit(not (os.statvfs(sys.argv[1]).f_flag & os.ST_RDONLY))",
                 str(git_dir / "objects")],
                capture_output=True, text=True, timeout=10,
            )
            if probe.returncode == 0:
                return mount

        # Containers can prohibit nested mount namespaces. On those runners,
        # enforce the same write restriction recursively for the unprivileged CLI.
        for path in [git_dir, *git_dir.rglob("*")]:
            mode = stat.S_IMODE(path.stat().st_mode)
            self.addCleanup(path.chmod, mode)
            path.chmod(mode & ~0o222)
        if os.access(git_dir / "objects", os.W_OK):
            self.skipTest("Read-only fixture requires bwrap or an unprivileged user")
        return []


DECLARED = f"{SERVER}/test/release_checks_test.dart"
# A test that stages other suites and repo files at runtime. Without its
# declaration it is a source reader of all of test/ ('test/$name' is cut at
# the interpolation) and a repo-files test; with it, exactly what it lists.
DECLARED_FILES = {
    f"{SERVER}/lib/env.dart": "",
    f"{SERVER}/lib/floor.dart": "import 'env.dart';\n",
    f"{SERVER}/lib/other.dart": "",
    f"{SERVER}/test/staged_suite_test.dart": "import 'package:tentura_server/floor.dart';\n",
    f"{SERVER}/test/other_test.dart": "import 'package:tentura_server/other.dart';\n",
    f"{SERVER}/test/plain_reader_test.dart": "import 'dart:io';\nfinal t = File('test/$name');\n",
    # A staged suite that is itself a reader of test/: in the staged release
    # it reads the staged copies, so its reads do not carry over.
    f"{SERVER}/test/staged_reader_test.dart": "import 'dart:io';\nfinal t = File('test/$name');\n",
    f"{SERVER}/test/docs_test.dart": "@Tags(['repo-files'])\nlibrary;\n",
    DECLARED: (
        "@Tags(['repo-files'])\nlibrary;\n"
        "// affected-tests-input: packages/server/test/staged_suite_test.dart\n"
        "// affected-tests-input: packages/server/test/staged_reader_test.dart\n"
        "// affected-tests-input: packages/client/pubspec.yaml\n"
        "//   affected-tests-input:   scripts/\n"
        "import 'dart:io';\nfinal t = File('test/$name');\n"
    ),
    f"{CLIENT}/pubspec.yaml": "name: tentura\n",
    "scripts/release.sh": "",
    "docs/x.md": "",
}


class DeclaredInputsTest(unittest.TestCase):
    """`// affected-tests-input: <path>` lines replace the reader and
    repo-files guesses for the test that carries them."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)

    def graph(self, files=DECLARED_FILES):
        for path, text in files.items():
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            (self.root / path).write_text(text)
        return Graph(self.root)

    def names(self, graph, *changed):
        sel = select(graph, SERVER, list(changed), absent, absent)
        return sorted(Path(t).name for t in sel.tests)

    def test_unrelated_test_change_does_not_select_the_declared_test(self):
        # The two readers read all of test/; the declared test reads only what
        # it lists, and a listed suite selected as a reader does not carry it.
        self.assertEqual(
            self.names(self.graph(), f"{SERVER}/test/other_test.dart"),
            ["other_test.dart", "plain_reader_test.dart", "staged_reader_test.dart"],
        )

    def test_change_reaching_a_declared_dart_input_selects_it(self):
        graph = self.graph()
        self.assertEqual(
            self.names(graph, f"{SERVER}/lib/env.dart"),
            ["release_checks_test.dart", "staged_suite_test.dart"],
        )
        self.assertEqual(
            self.names(graph, f"{SERVER}/test/staged_reader_test.dart"),
            ["plain_reader_test.dart", "release_checks_test.dart", "staged_reader_test.dart"],
        )

    def test_declared_paths_and_directories_select_it_and_repo_files_does_not(self):
        graph = self.graph()
        for path in (f"{CLIENT}/pubspec.yaml", "scripts/release.sh"):
            with self.subTest(path=path):
                self.assertEqual(
                    self.names(graph, path), ["docs_test.dart", "release_checks_test.dart"]
                )
        self.assertEqual(self.names(graph, "docs/x.md"), ["docs_test.dart"])

    def test_declared_test_is_no_source_reader(self):
        graph = self.graph()
        self.assertEqual(
            sorted(Path(f).name for f in graph.source_readers(SERVER)),
            ["plain_reader_test.dart", "staged_reader_test.dart"],
        )
        self.assertEqual(
            graph.declared_inputs[DECLARED],
            (
                f"{SERVER}/test/staged_suite_test.dart",
                f"{SERVER}/test/staged_reader_test.dart",
                f"{CLIENT}/pubspec.yaml",
                "scripts/",
            ),
        )

    def test_missing_declared_path_voids_the_declaration(self):
        files = {
            **DECLARED_FILES,
            DECLARED: DECLARED_FILES[DECLARED].replace("scripts/", "scripts/gone/"),
        }
        graph = self.graph(files)
        self.assertNotIn(DECLARED, graph.declared_inputs)
        self.assertEqual(graph.invalid_declarations, {DECLARED: ["scripts/gone/"]})
        sel = select(graph, SERVER, [f"{SERVER}/test/other_test.dart"], absent, absent)
        self.assertIn(DECLARED, sel.tests)
        self.assertTrue(any("affected-tests-input" in note for note in sel.notes), sel.notes)
        self.assertIn("release_checks_test.dart", self.names(graph, "docs/x.md"))

    def test_whole_package_fallback_still_selects_it(self):
        sel = select(self.graph(), SERVER, ["pubspec.lock"], absent, absent)
        self.assertIn(DECLARED, sel.tests)

    def with_entry(self, old, new):
        return {**DECLARED_FILES, DECLARED: DECLARED_FILES[DECLARED].replace(old, new)}

    def assert_voided(self, graph):
        # The guesses apply again: a reader of all of test/.
        self.assertNotIn(DECLARED, graph.declared_inputs)
        self.assertIn(DECLARED, graph.invalid_declarations)
        self.assertIn(
            "release_checks_test.dart", self.names(graph, f"{SERVER}/test/other_test.dart")
        )

    def test_noncanonical_declared_path_voids_the_list(self):
        # Matching compares repo-relative strings, so only the canonical
        # spelling of an existing path can be listed.
        for entry in (
            "./packages/client/pubspec.yaml",
            "packages//client/pubspec.yaml",
            "packages/client/../client/pubspec.yaml",
            "packages/client/pubspec.yaml/",
            "scripts//",
        ):
            with self.subTest(entry=entry), tempfile.TemporaryDirectory() as tmp:
                self.root = Path(tmp)
                self.assert_voided(self.graph(self.with_entry("packages/client/pubspec.yaml", entry)
                                              if "pubspec" in entry else self.with_entry("scripts/", entry)))
        self.root = Path(self._tmp.name)
        graph = self.graph(self.with_entry("packages/client/pubspec.yaml", str(self.root / "docs/x.md")))
        self.assert_voided(graph)

    def test_symlinked_declared_path_voids_the_list(self):
        cases = {
            # The listed file is a link: its target's changes are not listed.
            "file": ("scripts/", "scripts/link.sh", lambda r: (r / "scripts/link.sh").symlink_to(r / "docs/x.md")),
            # A listed directory holds a link.
            "inside": ("scripts/", "scripts/", lambda r: (r / "scripts/docs").symlink_to(r / "docs")),
            # The listed path goes through a linked directory.
            "parent": ("scripts/", "linked/release.sh", lambda r: (r / "linked").symlink_to(r / "scripts")),
        }
        for name, (old, new, link) in cases.items():
            with self.subTest(case=name), tempfile.TemporaryDirectory() as tmp:
                self.root = Path(tmp)
                for path, text in DECLARED_FILES.items():
                    (self.root / path).parent.mkdir(parents=True, exist_ok=True)
                    (self.root / path).write_text(text)
                link(self.root)
                self.assert_voided(self.graph(self.with_entry(old, new)))

    def test_git_ignored_venv_and_node_modules_links_keep_the_list(self):
        # The main checkout has scripts/*/.venv and node_modules links that git
        # ignores; they voided the release suite's list on every landing gate.
        # A change can never be behind them unless they point elsewhere in the
        # repository.
        def tree(extra_link, *, absolute_lib64=False):
            for path, text in DECLARED_FILES.items():
                (self.root / path).parent.mkdir(parents=True, exist_ok=True)
                (self.root / path).write_text(text)
            subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)
            (self.root / ".gitignore").write_text(".venv/\nnode_modules/\n")
            venv = self.root / "scripts/tool/.venv"
            (venv / "lib").mkdir(parents=True)
            lib64_target = (venv / "lib").absolute() if absolute_lib64 else "lib"
            (venv / "lib64").symlink_to(lib64_target)
            (venv / "bin").mkdir()
            (venv / "bin/python3").symlink_to(sys.executable)
            bin_dir = self.root / "scripts/e2e/node_modules/.bin"
            bin_dir.mkdir(parents=True)
            (bin_dir.parent / "pw").mkdir()
            (bin_dir / "pw").symlink_to("../pw")
            if extra_link:
                extra_link(self.root)
            return Graph(self.root)

        for absolute in (False, True):
            with self.subTest(absolute_lib64=absolute), tempfile.TemporaryDirectory() as tmp:
                self.root = Path(tmp)
                graph = tree(None, absolute_lib64=absolute)
                self.assertEqual(graph.invalid_declarations, {})
                self.assertIn("scripts/", graph.declared_inputs[DECLARED])
                self.assertNotIn(
                    "release_checks_test.dart", self.names(graph, f"{SERVER}/test/other_test.dart")
                )

        def through_tracked(r):
            # An ignored venv link whose first hop is a tracked link elsewhere
            # in the repository; only the final target is outside it.
            (r / "docs/ext").symlink_to(sys.executable)
            subprocess.run(["git", "add", "docs/ext"], cwd=r, check=True)
            (r / "scripts/tool/.venv/bin/py").symlink_to(r / "docs/ext")

        def tracked_inside(r):
            (r / "scripts/inside").symlink_to(r / "scripts/release.sh")
            subprocess.run(["git", "add", "scripts/inside"], cwd=r, check=True)

        def ignored_outside_tree(r):
            # Ignored by its own pattern, but not inside a .venv/node_modules tree.
            (r / ".gitignore").write_text(".venv/\nnode_modules/\nlocal-link\n")
            (r / "scripts/local-link").symlink_to(sys.executable)

        outside = tempfile.TemporaryDirectory()
        self.addCleanup(outside.cleanup)

        def dotdot_through_dir_link(r):
            # «<outside>/up/../docs/x.md» with up -> <repo>/scripts: the kernel
            # reaches the tracked <repo>/docs/x.md, while a lexical `..`
            # (normpath) lands outside the repository.
            up = Path(outside.name) / f"up-{r.name}"
            up.symlink_to(r / "scripts")
            (r / "scripts/tool/.venv/bin/doc").symlink_to(f"{up}/../docs/x.md")

        def force_added_in_venv(r):
            # Tracked despite the ignore rule: a change to it is a changed path.
            (r / "scripts/tool/.venv/bin/tracked").symlink_to(sys.executable)
            subprocess.run(["git", "add", "-f", "scripts/tool/.venv/bin/tracked"], cwd=r, check=True)

        cases = {
            "dotdot-through-directory-link": dotdot_through_dir_link,
            "force-added-inside-venv": force_added_in_venv,
            # Ignored, but its target is in the repository outside the list.
            "ignored-to-repo": lambda r: (r / "scripts/tool/.venv/docs").symlink_to(r / "docs"),
            # Ignored, ends outside the repository, but crosses a tracked link.
            "ignored-through-tracked": through_tracked,
            # Ignored, but its parent hop leaves the venv inside the repository.
            "ignored-via-parent": lambda r: (r / "scripts/tool/.venv/up").symlink_to("../../release.sh"),
            # Not ignored (tracked).
            "tracked-inside": tracked_inside,
            "ignored-outside-venv-or-node-modules": ignored_outside_tree,
        }
        for name, link in cases.items():
            with self.subTest(case=name), tempfile.TemporaryDirectory() as tmp:
                self.root = Path(tmp)
                self.assert_voided(tree(link))
        self.root = Path(self._tmp.name)

    def test_listed_directory_matches_itself_with_or_without_slash(self):
        graph = self.graph(self.with_entry("scripts/", "scripts"))
        self.assertIn("scripts/", graph.declared_inputs[DECLARED])
        for path in ("scripts", "scripts/release.sh"):
            with self.subTest(path=path):
                self.assertIn("release_checks_test.dart", self.names(graph, path))
        self.assertNotIn("release_checks_test.dart", self.names(graph, "scripts2/x.sh"))


ASSET_READER = f"{SERVER}/lib/guide.dart"
ASSET_FILES = {
    ASSET_READER: (
        "// affected-tests-input: packages/server/assets/guide/\n"
        "import 'dart:io';\nfinal d = Directory('assets/guide/');\n"
    ),
    f"{SERVER}/lib/router.dart": "import 'guide.dart';\n",
    f"{SERVER}/lib/other.dart": "",
    f"{SERVER}/test/router_test.dart": "import 'package:tentura_server/router.dart';\n",
    f"{SERVER}/test/other_test.dart": "import 'package:tentura_server/other.dart';\n",
    # Reads the files directly, without importing the reader.
    f"{SERVER}/test/guide_files_test.dart": "import 'dart:io';\nfinal f = File('assets/guide/en/a.md');\n",
    # Names one asset by its file name only.
    f"{SERVER}/test/topic_test.dart": "const topic = 'b.md';\n",
    f"{SERVER}/assets/guide/en/a.md": "a\n",
    f"{SERVER}/assets/guide/en/b.md": "b\n",
    f"{SERVER}/assets/logo.png": "",
}


class AssetInputsTest(unittest.TestCase):
    """A lib file declaring the asset it reads narrows an asset change from the
    whole package to the declaring file's importers and the files naming it."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)

    def select(self, files, *changed):
        for path, text in files.items():
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            (self.root / path).write_text(text)
        return select(Graph(self.root), SERVER, list(changed), absent, absent)

    def names(self, sel):
        return sorted(Path(t).name for t in sel.tests)

    def test_declared_asset_selects_importers_of_the_reader_and_files_naming_it(self):
        sel = self.select(ASSET_FILES, f"{SERVER}/assets/guide/en/a.md")
        self.assertEqual(sel.fallbacks, [])
        self.assertEqual(self.names(sel), ["guide_files_test.dart", "router_test.dart"])

    def test_file_naming_the_changed_asset_is_selected(self):
        sel = self.select(ASSET_FILES, f"{SERVER}/assets/guide/en/b.md")
        self.assertEqual(
            self.names(sel), ["guide_files_test.dart", "router_test.dart", "topic_test.dart"]
        )

    def test_git_ls_files_glob_pattern_selects_the_whole_package(self):
        files = dict(ASSET_FILES)
        files[f"{SERVER}/test/glob_reader_test.dart"] = (
            "import 'dart:io';\n"
            "final _ = Process.run('git', ['ls-files', 'assets/**/*.md']);\n"
        )
        sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
        self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])

    def test_wildcard_asset_declaration_selects_the_whole_package(self):
        files = dict(ASSET_FILES)
        files[ASSET_READER] = (
            "// affected-tests-input: packages/server/assets/**/*.md\n"
            "import 'dart:io';\nfinal d = Directory('assets/guide/');\n"
        )
        sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
        self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])

    def test_undeclared_asset_selects_the_whole_package(self):
        sel = self.select(
            ASSET_FILES, f"{SERVER}/assets/guide/en/a.md", f"{SERVER}/assets/logo.png"
        )
        # Narrowing is all or nothing across the changed assets.
        self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md", "assets/logo.png"])
        self.assertIn(f"{SERVER}/test/other_test.dart", sel.tests)

    def test_unusable_asset_declaration_keeps_every_asset_whole_package(self):
        for bad in (
            "packages/server/assets/gone/",
            "packages/server/assets/./guide/",
            "packages/server/lib/other.dart",
        ):
            with self.subTest(bad=bad):
                files = dict(ASSET_FILES)
                files[f"{SERVER}/lib/other.dart"] = f"// affected-tests-input: {bad}\n"
                sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
                self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])

    def test_symlinked_asset_directory_keeps_the_whole_package(self):
        files = dict(ASSET_FILES)
        sel = self.select(files)  # write the tree
        (self.root / SERVER / "assets/guide/link").symlink_to(self.root / SERVER / "lib")
        sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
        self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])

    def test_independent_reader_of_the_assets_root_keeps_the_whole_package(self):
        for literal in ("assets", "assets/", "$root/assets/$dir", "assets/gu"):
            with self.subTest(literal=literal):
                files = dict(ASSET_FILES)
                files[f"{SERVER}/test/scan_assets_test.dart"] = (
                    "import 'dart:io';\n"
                    f"final d = Directory('{literal}').listSync(recursive: true);\n"
                )
                sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
                self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])

    def test_sibling_asset_or_unrelated_word_does_not_block(self):
        files = dict(ASSET_FILES)
        files[f"{SERVER}/test/logo_test.dart"] = (
            "final a = 'assets/logo.png';\nconst c = 'app-assets-v1';\n"
            "// Directory('assets') in a comment\n"
        )
        sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
        self.assertEqual(sel.fallbacks, [])
        self.assertNotIn(f"{SERVER}/test/logo_test.dart", sel.tests)

    def test_stale_declaration_keeps_the_whole_package(self):
        # The reader builds the path without spelling the declared folder.
        files = dict(ASSET_FILES)
        files[ASSET_READER] = (
            "// affected-tests-input: packages/server/assets/guide/\n"
            "import 'dart:io';\nfinal d = Directory(['assets', 'gu' 'ide'].join('/'));\n"
        )
        sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
        self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])

    def test_malformed_marker_next_to_a_valid_one_keeps_the_whole_package(self):
        for bad in (
            "// affected-tests-input:",
            "// affected-tests-input: packages/server/assets/guide/ // see above",
            "final x = 1; // affected-tests-input: packages/server/assets/guide/",
        ):
            with self.subTest(bad=bad):
                files = dict(ASSET_FILES)
                files[ASSET_READER] = files[ASSET_READER] + bad + "\n"
                sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
                self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])

    def test_test_with_a_malformed_marker_is_selected_by_every_change(self):
        # Its valid line (lib/other.dart) must not be lost: the test is
        # selected for a change to other.dart, and for any other change.
        files = dict(ASSET_FILES)
        files[f"{SERVER}/test/declared_test.dart"] = (
            "// affected-tests-input: packages/server/lib/other.dart\n"
            "// affected-tests-input: packages/server/lib/router.dart trailing\n"
        )
        declared = f"{SERVER}/test/declared_test.dart"
        for changed in (
            f"{SERVER}/lib/other.dart",
            f"{SERVER}/lib/router.dart",
            f"{SERVER}/test/topic_test.dart",
        ):
            with self.subTest(changed=changed):
                self.assertIn(declared, self.select(files, changed).tests)

    def test_every_declaration_must_be_safe_when_several_change(self):
        files = dict(ASSET_FILES)
        files[f"{SERVER}/lib/logo.dart"] = (
            "// affected-tests-input: packages/server/assets/logo/\n"
            "final d = 'assets/logo/';\n"
        )
        files[f"{SERVER}/assets/logo/a.png"] = ""
        files[f"{SERVER}/test/partial_test.dart"] = "final d = 'assets/gu';\n"
        both = (f"{SERVER}/assets/guide/en/a.md", f"{SERVER}/assets/logo/a.png")
        for changed in (both[:1], both):
            with self.subTest(changed=changed):
                sel = self.select(files, *changed)
                self.assertEqual(sel.fallbacks, [c[len(SERVER) + 1:] for c in changed])
        # Without the partial spelling the two declarations narrow together.
        del files[f"{SERVER}/test/partial_test.dart"]
        (self.root / SERVER / "test/partial_test.dart").unlink()
        sel = self.select(files, *both)
        self.assertEqual(sel.fallbacks, [])

    def test_dot_segments_do_not_hide_a_reader(self):
        for literal in ("./assets", "assets/./$dir", "./assets/./", "$root/./assets"):
            with self.subTest(literal=literal):
                files = dict(ASSET_FILES)
                files[f"{SERVER}/test/scan_assets_test.dart"] = f"final d = '{literal}';\n"
                sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
                self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])

    def test_split_literal_is_the_documented_limit(self):
        # Accepted limit (module docstring): a path assembled from string
        # pieces is not seen; CI's package-level selection still runs it.
        files = dict(ASSET_FILES)
        files[f"{SERVER}/test/split_test.dart"] = (
            "import 'dart:io';\nfinal d = Directory('as' 'sets').listSync(recursive: true);\n"
        )
        sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
        self.assertEqual(sel.fallbacks, [])
        self.assertNotIn(f"{SERVER}/test/split_test.dart", sel.tests)

    def test_test_running_the_program_is_selected(self):
        for launch in (
            "Process.start(Platform.resolvedExecutable, ['run', 'bin/server.dart'])",
            "Process.run('dart', ['run', './bin/server.dart'])",
            "Process.run('dart', [Platform.script.resolve('../bin/server.dart').path])",
            "Process.run('dart', [p.join(root, 'bin', 'server.dart')])",
            "Process.run('dart', ['run', 'bin/utils/tool.dart'])",
            "Process.run('dart', [p.join(root, 'bin', 'tentura.dart')])",
            r"Process.run('dart', ['run', 'bin/\$entrypoint'])",
            "Process.run('bash', ['-c', 'dart run bin/tentura.dart'])",
        ):
            with self.subTest(launch=launch):
                files = dict(ASSET_FILES)
                files[f"{SERVER}/bin/server.dart"] = (
                    "import 'package:tentura_server/router.dart';\n"
                )
                files[f"{SERVER}/bin/tentura.dart"] = (
                    "import 'package:tentura_server/router.dart';\n"
                )
                files[f"{SERVER}/test/process_test.dart"] = (
                    f"import 'dart:io';\nfinal p = {launch};\n"
                )
                sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
                self.assertEqual(sel.fallbacks, [])
                self.assertIn(f"{SERVER}/test/process_test.dart", sel.tests)
                self.assertNotIn(f"{SERVER}/test/other_test.dart", sel.tests)

    def test_declaration_in_a_test_file_does_not_narrow_assets(self):
        files = dict(ASSET_FILES)
        files[ASSET_READER] = "import 'dart:io';\nfinal d = Directory('assets/guide/');\n"
        files[f"{SERVER}/test/guide_files_test.dart"] = (
            "// affected-tests-input: packages/server/assets/guide/\n"
        )
        sel = self.select(files, f"{SERVER}/assets/guide/en/a.md")
        self.assertEqual(sel.fallbacks, ["assets/guide/en/a.md"])


class RealTreeTest(unittest.TestCase):
    def test_agent_guide_change_selects_its_readers_not_the_package(self):
        graph = Graph(REPO)
        self.assertEqual(graph.invalid_asset_declarations, {})
        sel = select(
            graph, SERVER, [f"{SERVER}/assets/agent_guide/en/requests.md"],
            lambda _p: None, lambda _p: None,
        )
        self.assertEqual(sel.fallbacks, [])
        for suite in (
            "agent/mcp/agent_guide_files_test.dart",
            "agent/mcp/mcp_agent_guide_pg_test.dart",
            # Run the real server (bin/tentura.dart), which reads the guide.
            "agent/mcp/mcp_bearer_pg_test.dart",
            "app/contact_match_key_startup_pg_test.dart",
        ):
            self.assertIn(f"{SERVER}/test/{suite}", sel.tests, suite)
        self.assertLess(len(sel.tests), len(graph.tests(SERVER)))

    def test_real_declarations_name_existing_paths(self):
        graph = Graph(REPO)
        self.assertEqual(graph.invalid_declarations, {})
        release = f"{SERVER}/test/compatible_client_release_checks_test.dart"
        self.assertIn(release, graph.declared_inputs)
        # The suites it runs in its staged release are listed, so a change
        # reaching one of them through imports selects it.
        for suite in (
            "client_release_alignment_test.dart",
            "client_release_configuration_test.dart",
            "client_release_cutover_test.dart",
            "coordinated_client_release_test.dart",
            "release_assertion_discovery_test.dart",
        ):
            self.assertIn(f"{SERVER}/test/{suite}", graph.declared_inputs[release], suite)
        env = f"{SERVER}/lib/env.dart"
        sel = select(graph, SERVER, [env], lambda _p: None, lambda p: (REPO / p).read_text())
        self.assertIn(release, sel.tests)

    def test_cli_runs_on_the_real_tree(self):
        out = subprocess.run(
            [sys.executable, str(SCRIPT), CLIENT],
            cwd=REPO,
            check=True,
            capture_output=True,
            text=True,
        ).stdout
        for line in out.splitlines():
            self.assertTrue(line.startswith("test/") and line.endswith("_test.dart"), line)
            self.assertTrue((REPO / CLIENT / line).is_file(), line)

    def test_real_graph_sees_the_test_trees_and_the_hubs(self):
        graph = Graph(REPO)
        self.assertGreater(len(graph.tests(CLIENT)), 500)
        self.assertGreater(len(graph.tests(SERVER)), 200)
        # The hub the GraphQL rule steps around is where the rule expects it.
        hub = f"{CLIENT}/lib/data/gql/_g/serializers.gql.dart"
        if (REPO / hub).is_file():
            self.assertGreater(len(graph.importers[hub]), 100)
        # The generated L10n the ARB rule maps keys to (git-ignored: the CI
        # lints shard runs no codegen).
        l10n = f"{CLIENT}/lib/ui/l10n/l10n.dart"
        if (REPO / l10n).is_file():
            self.assertIn(l10n, graph.files)
        # hook/ is walked; source readers are found without a list.
        self.assertIn(f"{CLIENT}/hook/build/web_build_version.dart", graph.files)
        readers = graph.source_readers(CLIENT)
        for name in ("home_tab_spec_test.dart", "verify_web_version_consistency_test.dart"):
            self.assertTrue(any(f.endswith("/" + name) for f in readers), name)
        self.assertTrue(
            any(f.endswith("/scoped_main_db_access_test.dart") for f in graph.source_readers(SERVER))
        )

    def test_real_schema_parses_into_definitions(self):
        schema = REPO / CLIENT / "lib/data/gql/schema.graphql"
        if not schema.is_file():
            self.skipTest("no client schema")
        text = schema.read_text()
        definitions = _sdl_definitions(text)
        self.assertIsNotNone(definitions)
        self.assertIn(("type", "query_root"), definitions)
        self.assertIsNotNone(_sdl_members(definitions[("type", "query_root")]))
        self.assertEqual(_schema_changes(text, text), [])
        # The Ferry form the rule looks for (generated, git-ignored: only
        # where codegen ran).
        hub = REPO / CLIENT / "lib/data/gql/_g/schema.schema.gql.dart"
        if hub.is_file():
            enum = next(name for kind, name in definitions if kind == "enum")
            self.assertIn(f"class G{enum}", hub.read_text())


if __name__ == "__main__":
    unittest.main()
