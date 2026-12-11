import 'package:analyzer/error/error.dart' show DiagnosticSeverity;
import 'package:analyzer/src/diagnostic/diagnostic.dart' as diag;
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:tentura_lints/src/rules/cubit_requires_use_case_for_multi_repos.dart';
import 'package:tentura_lints/src/rules/no_cubit_to_data_service_imports.dart';
import 'package:tentura_lints/src/rules/no_domain_to_data_imports.dart';
import 'package:tentura_lints/src/rules/no_operational_pill_widgets.dart';
import 'package:tentura_lints/src/rules/no_raw_border_radius.dart';
import 'package:tentura_lints/src/rules/no_raw_circular_progress_in_features.dart';
import 'package:tentura_lints/src/rules/no_raw_edge_insets.dart';
import 'package:tentura_lints/src/rules/no_raw_graphql_in_dart.dart';
import 'package:tentura_lints/src/rules/no_request_domain_entity.dart';
import 'package:tentura_lints/src/rules/no_router_import_outside_app.dart';
import 'package:tentura_lints/src/rules/use_tentura_top_bar.dart';
import 'package:test/test.dart' show contains, expect;
import 'package:test_reflective_loader/test_reflective_loader.dart';

@reflectiveTest
class NoDomainToDataImportsTest extends AnalysisRuleTest {
  @override
  String get testFileName => 'domain/entity.dart';

  @override
  void setUp() {
    rule = NoDomainToDataImports();
    super.setUp();
  }

  Future<void> test_reports_data_import() async {
    await assertDiagnostics(
      '''
import 'package:tentura/data/repository/foo_repository.dart';
''',
      [
        lint(0, 61),
        error(diag.uriDoesNotExist, 7, 53),
      ],
    );
  }

  Future<void> test_allows_domain_import() async {
    await assertDiagnostics(
      '''
import 'package:tentura/domain/entity/foo.dart';
''',
      [error(diag.uriDoesNotExist, 7, 40)],
    );
  }
}

@reflectiveTest
class NoCubitToDataServiceImportsTest extends AnalysisRuleTest {
  @override
  String get testFileName => 'ui/bloc/sample_cubit.dart';

  @override
  void setUp() {
    rule = NoCubitToDataServiceImports();
    super.setUp();
  }

  Future<void> test_reports_data_service_import() async {
    await assertDiagnostics(
      '''
import 'package:tentura/data/service/remote_api_client.dart';
''',
      [
        lint(0, 61),
        error(diag.uriDoesNotExist, 7, 53),
      ],
    );
  }

  Future<void> test_allows_repository_import() async {
    await assertDiagnostics(
      '''
import 'package:tentura/data/repository/foo_repository.dart';
''',
      [error(diag.uriDoesNotExist, 7, 53)],
    );
  }
}

@reflectiveTest
class CubitRequiresUseCaseForMultiReposTest extends AnalysisRuleTest {
  @override
  String get testFileName =>
      'packages/client/lib/features/foo/ui/bloc/foo_cubit.dart';

  @override
  void setUp() {
    rule = CubitRequiresUseCaseForMultiRepos();

    newPackage('bloc').addFile(
      'lib/bloc.dart',
      'class Cubit<T> {\n  Cubit(T state);\n}\n',
    );

    final tentura = newPackage('tentura');
    tentura.addFile(
      'lib/data/repository/foo_repository.dart',
      'class FooRepository {}\n',
    );
    tentura.addFile(
      'lib/data/repository/bar_repository.dart',
      'class BarRepository {}\n',
    );
    tentura.addFile(
      'lib/domain/use_case/foo_case.dart',
      'class FooCase {}\n',
    );

    super.setUp();
  }

  Future<void> test_reports_multi_repo_without_case() async {
    await assertDiagnostics(
      '''
import 'package:bloc/bloc.dart';
import 'package:tentura/data/repository/foo_repository.dart';
import 'package:tentura/data/repository/bar_repository.dart';

class FooCubit extends Cubit<int> {
  FooCubit(this._foo, this._bar) : super(0);

  final FooRepository _foo;
  final BarRepository _bar;
}
''',
      [lint(196, 42)],
    );
  }

  Future<void> test_allows_multi_repo_with_case() async {
    await assertDiagnostics(
      '''
import 'package:bloc/bloc.dart';
import 'package:tentura/data/repository/foo_repository.dart';
import 'package:tentura/data/repository/bar_repository.dart';
import 'package:tentura/domain/use_case/foo_case.dart';

class FooCubit extends Cubit<int> {
  FooCubit(this._foo, this._bar, this._case) : super(0);

  final FooRepository _foo;
  final BarRepository _bar;
  final FooCase _case;
}
''',
      const [],
    );
  }
}

@reflectiveTest
class NoRawGraphqlInDartTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = NoRawGraphqlInDart();
    super.setUp();
  }

  Future<void> test_reports_gql_call() async {
    await assertDiagnostics(
      "import 'package:gql/gql.dart';\n"
      'void main() {\n'
      "  gql('query Foo { id }');\n"
      '}\n',
      [
        error(diag.uriDoesNotExist, 7, 22),
        error(diag.undefinedFunction, 47, 3),
        lint(51, 18),
      ],
    );
  }

  Future<void> test_reports_interpolated_gql_call() async {
    await assertDiagnostics(
      r'''
void gql(String document) {}
void load(String id) {
  gql('query { user(id: "$id") { id } }');
}
''',
      [lint(58, 34)],
    );
  }

  Future<void> test_reports_adjacent_gql_call_with_interpolation() async {
    await assertDiagnostics(
      r'''
void gql(String document) {}
void load(String id) {
  gql('query { user(id: "' '$id' '") { id } }');
}
''',
      [lint(58, 40)],
    );
  }

  Future<void>
  test_reports_adjacent_strings_starting_with_interpolation() async {
    await assertDiagnostics(
      r'''
void postGraphQl(String document) {}
void load(String id) {
  postGraphQl('query { user(id: "$id")' ' { id } }');
}
''',
      [lint(74, 37)],
    );
  }

  Future<void> test_allows_regular_string() async {
    await assertNoDiagnostics(
      '''
const title = 'hello world';
''',
    );
  }

  /// tentura-7xz: interpolated documents must not bypass the rule.
  Future<void> test_reports_interpolated_mutation_document() async {
    await assertDiagnostics(
      r'''
Future<void> postGraphQl(String q) async {}
Future<void> userSubscribe(String objectUserId) async {
  await postGraphQl(
    'mutation { userSubscribe(objectId: "$objectUserId") }',
  );
}
''',
      [lint(125, 55)],
    );
  }

  /// tentura-7xz: non-string interpolation inside a GraphQL document.
  Future<void> test_reports_interpolated_query_with_expression_holes() async {
    await assertDiagnostics(
      r'''
Future<void> postGraphQl(String q) async {}
Future<void> load(bool showClosed, bool participatedOnly) async {
  await postGraphQl(
    'query { constellationField(showClosed: $showClosed, participatedOnly: $participatedOnly) { id } }',
  );
}
''',
      [lint(135, 99)],
    );
  }

  /// tentura-7xz: adjacent string segments with an interpolation hole.
  Future<void> test_reports_adjacent_strings_with_interpolation_hole() async {
    await assertDiagnostics(
      r'''
Future<void> postGraphQl(String q) async {}
Future<void> subscribe(String objectUserId) async {
  await postGraphQl(
    'mutation { userSubscribe(objectId: "'
    '$objectUserId'
    '") }',
  );
}
''',
      [lint(121, 69)],
    );
  }
}

@reflectiveTest
class NoRawGraphqlInDartIntegrationTestScopeTest extends AnalysisRuleTest {
  @override
  String get testFileName =>
      'packages/client/integration_test/support/e2e_probe.dart';

  @override
  void setUp() {
    rule = NoRawGraphqlInDart();
    super.setUp();
  }

  /// Only `packages/<pkg>/test/` is excluded; integration_test must stay in scope.
  Future<void>
  test_reports_interpolated_document_under_integration_test() async {
    await assertDiagnostics(
      r'''
Future<void> postGraphQl(String q) async {}
void userSubscribe(String objectUserId) {
  postGraphQl('mutation { userSubscribe(objectId: "$objectUserId") }');
}
''',
      [lint(100, 55)],
    );
  }
}

@reflectiveTest
class NoRawGraphqlInDartClientTestScopeTest extends AnalysisRuleTest {
  @override
  String get testFileName =>
      'packages/client/test/data/service/some_link_test.dart';

  @override
  void setUp() {
    rule = NoRawGraphqlInDart();
    super.setUp();
  }

  /// Transport-level tests hand-build a document on purpose; the rule must not
  /// fire under `packages/<pkg>/test/`.
  Future<void> test_allows_raw_document_in_package_test_dir() async {
    await assertNoDiagnostics(
      '''
const doc = 'mutation Foo { Foo(id: 1) }';
''',
    );
  }
}

@reflectiveTest
class NoRawEdgeInsetsTest extends AnalysisRuleTest {
  @override
  String get testFileName =>
      'packages/client/lib/features/foo/ui/widget/foo.dart';

  @override
  void setUp() {
    rule = NoRawEdgeInsets();
    super.setUp();
  }

  Future<void> test_reports_numeric_edge_insets() async {
    await assertDiagnostics(
      '''
final a = EdgeInsets.all(8);
class EdgeInsets {
  const EdgeInsets.all(double v);
}
''',
      [lint(25, 1)],
    );
  }

  Future<void> test_allows_token_derived_edge_insets() async {
    await assertNoDiagnostics(
      '''
class EdgeInsets {
  const EdgeInsets.all(double v);
}
class Tt {
  double get cardPadding => 12;
}
final t = Tt();
final a = EdgeInsets.all(t.cardPadding);
''',
    );
  }
}

@reflectiveTest
class NoRawBorderRadiusTest extends AnalysisRuleTest {
  @override
  String get testFileName =>
      'packages/client/lib/features/foo/ui/widget/foo.dart';

  @override
  void setUp() {
    rule = NoRawBorderRadius();
    super.setUp();
  }

  Future<void> test_reports_numeric_border_radius() async {
    await assertDiagnostics(
      '''
final a = BorderRadius.circular(8);
class BorderRadius {
  const BorderRadius.circular(double v);
}
''',
      [lint(32, 1)],
    );
  }

  Future<void> test_allows_token_derived_border_radius() async {
    await assertNoDiagnostics(
      '''
class BorderRadius {
  const BorderRadius.circular(double v);
}
class Tt {
  double get cardRadius => 10;
}
final t = Tt();
final a = BorderRadius.circular(t.cardRadius);
''',
    );
  }
}

@reflectiveTest
class NoRequestDomainEntityTest extends AnalysisRuleTest {
  @override
  String get testFileName => 'domain/request_entity.dart';

  @override
  void setUp() {
    rule = NoRequestDomainEntity();
    super.setUp();
  }

  Future<void> test_reports_request_entity_class() async {
    await assertDiagnostics(
      '''
class Request {}
''',
      [lint(0, 16)],
    );
  }

  Future<void> test_allows_beacon_entity_class() async {
    await assertDiagnostics(
      '''
class Beacon {}
''',
      [],
    );
  }
}

@reflectiveTest
class NoRouterImportOutsideAppTest extends AnalysisRuleTest {
  @override
  String get testFileName => 'features/foo/ui/widget/foo_card.dart';

  @override
  void setUp() {
    rule = NoRouterImportOutsideApp();
    super.setUp();
  }

  /// The migration is done, so a new router import fails `dart analyze`
  /// (and with it scripts/check-custom-lints.sh), not only the baseline.
  void test_is_an_error() {
    expect(NoRouterImportOutsideApp.code.severity, DiagnosticSeverity.ERROR);
  }

  Future<void> test_reports_router_package_import() async {
    await assertDiagnostics(
      '''
import 'package:tentura/app/router/root_router.dart';
''',
      [
        lint(0, 53),
        error(diag.uriDoesNotExist, 7, 45),
      ],
    );
  }

  Future<void> test_reports_relative_router_import() async {
    newFile('$testPackageLibPath/app/router/home_tab_branches.dart', '');
    await assertDiagnostics(
      '''
import '../../../../app/router/home_tab_branches.dart';
''',
      [
        lint(0, 55),
        error(diag.unusedImport, 7, 47),
      ],
    );
  }

  Future<void> test_reports_router_export() async {
    await assertDiagnostics(
      '''
export 'package:tentura/app/router/root_router.dart';
''',
      [
        lint(0, 53),
        error(diag.uriDoesNotExist, 7, 45),
      ],
    );
  }

  /// Import-graph test selection follows conditional URIs, so the lint does.
  Future<void> test_reports_conditional_router_import() async {
    await assertDiagnostics(
      '''
import 'package:tentura/ui/navigation/app_navigator.dart'
    if (dart.library.js_interop) 'package:tentura/app/router/root_router.dart';
''',
      [
        lint(0, 137),
        error(diag.uriDoesNotExist, 7, 50),
      ],
    );
  }

  Future<void> test_allows_navigation_port_import() async {
    await assertDiagnostics(
      '''
import 'package:tentura/ui/navigation/app_navigator.dart';
''',
      [error(diag.uriDoesNotExist, 7, 50)],
    );
  }

  Future<void> test_allows_route_page_screen() async {
    await assertDiagnostics(
      '''
import 'package:tentura/app/router/root_router.dart';

class RoutePage {
  const RoutePage();
}

@RoutePage()
class FooScreen {}
''',
      [error(diag.uriDoesNotExist, 7, 45)],
    );
  }
}

@reflectiveTest
class NoRouterImportOutsideAppInAppTest extends AnalysisRuleTest {
  @override
  String get testFileName => 'app/di/modules.dart';

  @override
  void setUp() {
    rule = NoRouterImportOutsideApp();
    super.setUp();
  }

  Future<void> test_allows_router_import_in_app() async {
    await assertDiagnostics(
      '''
import 'package:tentura/app/router/root_router.dart';
''',
      [error(diag.uriDoesNotExist, 7, 45)],
    );
  }
}

@reflectiveTest
class UseTenturaTopBarTest extends AnalysisRuleTest {
  @override
  String get testFileName =>
      'packages/client/lib/features/foo/ui/screen/foo_screen.dart';

  @override
  void setUp() {
    rule = UseTenturaTopBar();
    super.setUp();
  }

  Future<void> test_reports_raw_app_bar() async {
    await assertDiagnostics(
      '''
final a = AppBar();
class AppBar {
  const AppBar();
}
''',
      [lint(10, 6)],
    );
  }

  Future<void> test_reports_raw_sliver_app_bar() async {
    await assertDiagnostics(
      '''
final a = SliverAppBar();
class SliverAppBar {
  const SliverAppBar();
}
''',
      [lint(10, 12)],
    );
  }

  Future<void> test_allows_tentura_top_bar() async {
    await assertNoDiagnostics(
      '''
final a = TenturaTopBar.of();
class TenturaTopBar {
  static Object of() => Object();
}
''',
    );
  }
}

@reflectiveTest
class ImmersiveTopBarExemptionsTest extends AnalysisRuleTest {
  @override
  String get testPackageRootPath => '$workspaceRootPath/packages/client';

  @override
  String get testFileName =>
      'features/beacon_threads/ui/widget/room_attachment_widgets.dart';

  @override
  void setUp() {
    rule = UseTenturaTopBar();
    super.setUp();
  }

  Future<void>
  test_preserves_immersive_exemptions_and_reports_room_app_bar() async {
    const source = '''
final a = const AppBar();
class AppBar {
  const AppBar();
}
''';
    final diagnostic = lint(source.indexOf('AppBar'), 6);
    final ordinaryView = newFile(
      '$testPackageLibPath/ui/widget/document_viewer.dart',
      source,
    );
    await assertDiagnosticsInFile(ordinaryView.path, [diagnostic]);

    for (final path in [
      'ui/widget/beacon_gallery_viewer.dart',
      'ui/widget/tentura_fullscreen_image_viewer.dart',
      'features/geo/ui/dialog/choose_location_dialog.dart',
      'ui/dialog/qr_scan_dialog.dart',
    ]) {
      final file = newFile('$testPackageLibPath/$path', source);
      await assertNoDiagnosticsInFile(file.path);
    }

    await assertDiagnostics(source, [diagnostic]);
  }
}

@reflectiveTest
class NoRawCircularProgressInFeaturesTest extends AnalysisRuleTest {
  @override
  String get testFileName =>
      'packages/client/lib/features/foo/ui/widget/foo.dart';

  @override
  void setUp() {
    rule = NoRawCircularProgressInFeatures();
    super.setUp();
  }

  Future<void> test_reports_raw_progress() async {
    await assertDiagnostics(
      '''
const w = CircularProgressIndicator();
class CircularProgressIndicator {
  const CircularProgressIndicator();
}
''',
      [lint(10, 27)],
    );
  }

  Future<void> test_reports_adaptive_progress() async {
    await assertDiagnostics(
      '''
final w = CircularProgressIndicator.adaptive();
class CircularProgressIndicator {
  const CircularProgressIndicator();
  static CircularProgressIndicator adaptive() => _cpi as CircularProgressIndicator;
}
const _cpi = Object();
''',
      [lint(10, 36)],
    );
  }

  Future<void> test_allows_design_system_progress() async {
    await assertNoDiagnostics(
      '''
const w = TenturaCircularProgress();
class TenturaCircularProgress {
  const TenturaCircularProgress();
}
''',
    );
  }
}

@reflectiveTest
class NoOperationalPillWidgetsInBeaconViewTest extends AnalysisRuleTest {
  @override
  String get testPackageRootPath => '$workspaceRootPath/client_fixture';

  @override
  String get testFileName =>
      'packages/client/lib/features/beacon_view/ui/widget/header.dart';

  @override
  void setUp() {
    rule = NoOperationalPillWidgetsInBeaconView();
    super.setUp();
  }

  Future<void> test_allows_detail_header_status_pill() async {
    await assertNoDiagnostics('''
final status = const TenturaStatusPill();
class TenturaStatusPill {
  const TenturaStatusPill();
}
''');
  }

  Future<void> test_reports_material_chip_with_status_pill_guidance() async {
    await assertDiagnostics(
      '''
final status = const Chip();
class Chip {
  const Chip();
}
''',
      [lint(21, 4)],
    );
    expect(
      NoOperationalPillWidgetsInBeaconView.code.problemMessage,
      contains('TenturaStatusPill for detail headers'),
    );
  }
}

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(NoDomainToDataImportsTest);
    defineReflectiveTests(NoCubitToDataServiceImportsTest);
    defineReflectiveTests(CubitRequiresUseCaseForMultiReposTest);
    defineReflectiveTests(NoRawGraphqlInDartTest);
    defineReflectiveTests(NoRawGraphqlInDartIntegrationTestScopeTest);
    defineReflectiveTests(NoRawGraphqlInDartClientTestScopeTest);
    defineReflectiveTests(NoOperationalPillWidgetsInBeaconViewTest);
    defineReflectiveTests(NoRawEdgeInsetsTest);
    defineReflectiveTests(NoRawBorderRadiusTest);
    defineReflectiveTests(NoRawCircularProgressInFeaturesTest);
    defineReflectiveTests(NoRequestDomainEntityTest);
    defineReflectiveTests(NoRouterImportOutsideAppTest);
    defineReflectiveTests(NoRouterImportOutsideAppInAppTest);
    defineReflectiveTests(UseTenturaTopBarTest);
    defineReflectiveTests(ImmersiveTopBarExemptionsTest);
  });
}
