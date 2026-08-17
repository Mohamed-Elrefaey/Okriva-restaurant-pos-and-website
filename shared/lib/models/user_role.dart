/// Role names and the permission predicates built on them.
///
/// `User.role` is a plain String coming from the server, so these checks were
/// previously written as bare string literals in 11 places across 5 files —
/// each normalising case slightly differently and each picking its own role
/// set, which is how `admin`/`manager` ended up meaning different things on
/// different screens. Compare through here instead.
///
/// The predicates deliberately mirror what each call site already did; they
/// unify the *spelling*, not the policy. Where two call sites genuinely
/// disagreed (see [canManageWebVisibility] vs [isAdmin]) both are kept so the
/// difference is explicit rather than accidental.
class UserRole {
  const UserRole._();

  static const String admin = 'ADMIN';
  static const String manager = 'MANAGER';
  static const String developer = 'DEVELOPER';
  static const String cashier = 'CASHIER';

  /// Case-insensitive normalisation — the server has historically returned
  /// both 'admin' and 'ADMIN'.
  static String normalize(String? role) => (role ?? '').trim().toUpperCase();

  static bool matches(String? role, String expected) =>
      normalize(role) == expected;

  /// Store-level administrator: can manage catalog, users and settings.
  static bool isAdmin(String? role) {
    final r = normalize(role);
    return r == admin || r == manager;
  }

  /// Adds DEVELOPER, which the backend also accepts on /api/admin/*.
  /// Used where the client gate should match the server's requireRoles list.
  static bool isAdminOrDeveloper(String? role) {
    final r = normalize(role);
    return r == admin || r == manager || r == developer;
  }

  static bool isDeveloper(String? role) => matches(role, developer);

  static bool isCashier(String? role) => matches(role, cashier);
}
