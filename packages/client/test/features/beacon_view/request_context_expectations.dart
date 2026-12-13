import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';

enum ContextRead { gate, membership, ownOffer, offers, forwards, closure }

String contextPhase(BeaconViewState state, ContextRead read) => switch (read) {
  ContextRead.gate => state.contextLoad.name,
  ContextRead.membership => state.membershipLoad.name,
  ContextRead.ownOffer => state.ownOfferLoad.name,
  ContextRead.offers => state.offersLoad.name,
  ContextRead.forwards => state.forwardsLoad.name,
  ContextRead.closure => state.closureLoad.name,
};

Object? offersLoadError(BeaconViewState state) => state.offersLoadError;

bool? authoritativeHelpOffered(BeaconViewState state) =>
    state.authoritativeHelpOffered;

bool contextSliceLoadedEmpty(BeaconViewState state, ContextRead read) =>
    switch (read) {
      ContextRead.membership => state.membershipLoadedEmpty,
      ContextRead.ownOffer => state.ownOfferLoadedEmpty,
      ContextRead.offers => state.offersLoadedEmpty,
      ContextRead.forwards => state.forwardsLoadedEmpty,
      ContextRead.closure => state.closureRead.isLoadedEmpty,
      ContextRead.gate => throw ArgumentError.value(
        read,
        'read',
        'not a slice',
      ),
    };
