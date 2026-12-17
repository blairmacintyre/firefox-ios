// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

/// WebXR Browser does not use Mozilla-hosted services (accounts and sync, push, telemetry,
/// experiments, sponsored content, VPN, hosted AI, surveys). Every place that would start or
/// surface one of them checks this switch; search for `MozillaServices.enabled` to find them.
/// Only tests change it, to exercise the upstream code paths.
enum MozillaServices {
    nonisolated(unsafe) static var enabled = false
}
