import 'package:get_it/get_it.dart';
import 'package:tentura/features/constellation/domain/use_case/field_dashboard_case.dart';

/// Consumer contract for an independent Dashboard projection. Any production
/// owner may expose the generic factory (including a callable service or a
/// registered tear-off). No event model or event cubit is part of the contract.
typedef ProjectionControls = ({
  void Function() hint,
  void Function() reload,
  void Function(String) switchAccount,
  void Function() close,
});

typedef ProjectionFactory =
    ProjectionControls Function<T>(
      String initialViewer,
      Future<T> Function(String) load,
      void Function(T) publish,
    );

/// Check the consumer contract statically against the running app's service.
ProjectionFactory productionProjectionFactory() =>
    GetIt.I<FieldDashboardCase>().call;
