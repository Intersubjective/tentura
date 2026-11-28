enum PhantomTieKind {
  knowEachOther('know_each_other'),
  fromVouchesTo('from_vouches_to'),
  toVouchesFrom('to_vouches_from');

  const PhantomTieKind(this.value);

  final String value;

  static PhantomTieKind? fromValue(String value) =>
      values.where((kind) => kind.value == value).firstOrNull;
}

typedef PhantomTie = ({
  String id,
  String fromId,
  String toId,
  PhantomTieKind kind,
});
