# Migrations

Each migration lives in `Tinycast/Migrations/` and runs before its state is read. It must be
idempotent. Verify changes with the corresponding harness.

| Migration | Repairs |
| --- | --- |
| `RetiredSettingsMigration` | Removes retired preference keys and the old Emoji shortcut. |
| `BundleIdentifierMigration` | Copies preferences, clipboard history, calculator and launcher history, and window parking state from the previous bundle identifier in each channel. Debug can also import from the original upstream Debug build. The previous build keeps its data. |
