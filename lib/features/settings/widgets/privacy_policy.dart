// Opens the in-app privacy policy (D27), shared by Settings › About &
// privacy and the onboarding consent step so both open the same page.

import 'package:flutter/material.dart';

import '../screens/privacy_policy_page.dart';

/// Pushes [PrivacyPolicyPage]. [placeholderSub] is ignored: it was the
/// "not online yet" toast's line, kept until onboarding stops passing it.
Future<void> openPrivacyPolicy(BuildContext context, {String? placeholderSub}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PrivacyPolicyPage()));
