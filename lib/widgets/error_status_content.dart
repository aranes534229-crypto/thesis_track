import 'package:flutter/material.dart';

import 'debug_error_details.dart';

class ErrorStatusContent extends StatelessWidget {
  const ErrorStatusContent({
    super.key,
    required this.message,
    required this.onLogout,
    this.errorDetails,
  });

  final String message;
  final VoidCallback onLogout;

  /// The real error. It is only shown in debug mode.
  final Object? errorDetails;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            DebugErrorDetails(error: errorDetails),
            const SizedBox(height: 24),
            OutlinedButton(onPressed: onLogout, child: const Text('Logout')),
          ],
        ),
      ),
    );
  }
}
