part of '_input_types.dart';

abstract final class InputBeaconHero {
  // No default: an omitted choice must not become an explicit clear.
  static final _icon = GraphQLFieldInput('heroIconId', graphQLString);
  static final _color = GraphQLFieldInput('heroColorId', graphQLString);
  static final fields = [_icon, _color];

  static BeaconHeroPatch fromArgs(Map<String, dynamic> args) =>
      BeaconHeroPatch.parse(
        icon: args.containsKey(_icon.name) ? (value: args[_icon.name]) : null,
        color: args.containsKey(_color.name)
            ? (value: args[_color.name])
            : null,
      );
}
