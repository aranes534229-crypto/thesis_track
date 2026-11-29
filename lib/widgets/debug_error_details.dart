import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

/// Shows the real error text under an error message, but only in debug mode.
///
/// Release builds never show technical details to the user, so this widget
/// takes up no space there.
class DebugErrorDetails extends StatelessWidget {
  const DebugErrorDetails({super.key, this.error, this.textAlign});

  final Object? error;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode || error == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        error.toString(),
        textAlign: textAlign ?? TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Colors.grey.shade600,
        ),
      ),
    );
  }
}
