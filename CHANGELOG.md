# Changelog

## 0.6.0

### Added
- `JxcRails::DeployEnv` (opt-in, loadable alone with `require "jxc_rails/deploy_env"`): `current` reads `DEPLOY_ENV`
  (`production`, `staging`, `preview`; unset is production; anything else raises `JxcRails::ConfigurationError`),
  `VersionApp` is a Rack app for `/version` (`{"sha":"<GIT_SHA>","env":"<env>"}`), and `guard!(databases:, host:,
  test_only:)` is a start-up guard that stops staging and preview from running against production names, and
  production from running with test names or settings. `rails_databases` lists the database names of the current
  Rails environment without connecting. Nothing is wired by the Railtie.

## 0.5.0

### Added
- `JxcRails::HotwireNative::Theme` and the `hotwire_theme(json)` helper: the app's colors (five roles, light and
  optional dark, from `:root` custom properties or literal `#RRGGBB`) served as `settings.theme` plus
  `settings.background_color` in the path configuration. Resolved once at boot and checked for WCAG 2.x 4.5:1 contrast;
  a bad theme raises `JxcRails::ConfigurationError` in test and is logged once and omitted elsewhere. Unconfigured
  apps are unchanged. Configure with `c.hotwire_native.theme.{light,dark,css_path}`.

## 0.4.0

**Requires Rails 8.0 or later** (`railties`/`activesupport >= 8.0`): `action_push_native` needs Rails 8, so apps
on Rails 7.x must stay on 0.3.x.

### Added
- `JxcRails::Push`: a thin layer over Rails' `action_push_native` (direct APNs). `Model` concern for the app's
  `ApplicationPushDevice` (`register` upserts by token and moves it to the new owner; `unregister` is the sign-out
  hook), `ControllerConcern` for a devices controller (`create`, and `destroy` of the caller's own device only).
  Sends are skipped with one log line while APNs credentials are not configured (no `config/push.yml`, no platform
  block, or blank keys); a malformed `config/push.yml` still raises. Payloads and
  tokens are never logged. An APNs 410 / `BadDeviceToken` destroys the device (action_push_native's own hook).
  Adds the `action_push_native ~> 0.3.1` dependency.
- `JxcRails::TimeZone` (#38): per-user IANA time zones (`Model`, `ControllerConcern`, `jxc_time_zone_capture_tag`,
  `TimeZone.use_for`).
- `JxcRails::R2Storage` (#37): Cloudflare R2 as the standard Active Storage backend (`r2` service block, boot check,
  `jxc_rails:storage:{install,check}` tasks).
- `JxcRails::SystemSpecs`: browser specs fail instead of skipping when the browser is missing, with named,
  verified viewports; phone viewports are set over CDP where `resize_to` hits a window floor (#16-#19, #26).
- `docs/new-hotwire-app.md`: guide for creating a new Rails + Hotwire Native app (#20, #22).

### Fixed
- `jxc_time_zone_capture_tag` renders its inline script with the CSP nonce.
- A stored `time_zone` that is not a valid IANA id falls back to the configured default zone (the around_action and
  `TimeZone.use_for`) instead of raising.
- `VariantProcessorCheck` no longer crashes at boot when Active Storage is absent (#36).
- Hotwire Native UA parsing only identifies the app when the UA carries the Hotwire Native marker, so
  HeadlessChrome, SamsungBrowser and Googlebot are no longer misread (#35).

### Changed
- Ruby 3.4.12 (#34); Rails 8.1.4.1 and dependency security bumps (#7, #8, #11, #13, #14, #15, #27, #29, #33).
