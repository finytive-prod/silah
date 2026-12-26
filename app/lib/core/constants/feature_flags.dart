/// Temporary release toggles. Flip to `true` when ready to launch a feature.
abstract final class FeatureFlags {
  /// Controls visibility and availability of Sandha creation/management.
  /// When `false`, Sandha is hidden from regular users and shown as
  /// "Upcoming" (disabled) to masjid admins.
  static const bool sandhaEnabled = true;
}
