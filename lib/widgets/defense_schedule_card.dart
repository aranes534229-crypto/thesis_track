import 'package:flutter/material.dart';

import '../services/defense_service.dart';
import 'debug_error_details.dart';

/// The defense schedule card.
///
/// It shows the group's schedule, or "No defense scheduled" when the group
/// has none. The "Add Defense Schedule" button only appears for the adviser,
/// and only while the group has no schedule yet. When a schedule exists,
/// the "Reschedule" button opens the same form with the current values.
///
/// The card never grows with the number of schedule changes. It only has a
/// "View schedule history" button. The full list is inside a dialog.
class DefenseScheduleCard extends StatelessWidget {
  const DefenseScheduleCard({
    super.key,
    required this.scheduleStream,
    required this.historyStream,
    required this.onLogout,
    this.onAddSchedule,
    this.onReschedule,
  });

  final Stream<DefenseSchedule?> scheduleStream;

  /// All the schedule changes, newest first. Used inside the dialog.
  final Stream<List<DefenseHistoryEntry>> historyStream;

  final VoidCallback onLogout;

  /// Null means the card is view only (the student).
  final VoidCallback? onAddSchedule;

  /// Opens the form with the current schedule, to move it.
  final void Function(DefenseSchedule schedule)? onReschedule;

  /// A small flat colored label. It is only a label, not a button.
  Widget _buildBadge(
    BuildContext context,
    String label, {
    required Color background,
    required Color foreground,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: foreground,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildVenueRow(BuildContext context, String venue) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.location_on_outlined,
          size: 18,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            venue,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      ],
    );
  }

  /// One line of a history entry, like "From:" or "Reason:". The label is
  /// put in a fixed width column so the values line up.
  Widget _buildHistoryLine(
    BuildContext context, {
    required String label,
    required Widget child,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 62,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }

  /// One schedule change. The date and time are on one line and the venue
  /// is on the line under it, so a long date and a long venue name never
  /// run into each other.
  Widget _buildHistoryEntry(BuildContext context, DefenseHistoryEntry entry) {
    final textStyle = Theme.of(context).textTheme.bodyMedium;
    final mutedStyle = Theme.of(context).textTheme.bodySmall;

    Widget side(String dateTime, String venue) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(dateTime, style: textStyle),
          const SizedBox(height: 2),
          Text(venue, style: mutedStyle),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHistoryLine(
          context,
          label: 'From:',
          child: side(
            DefenseService.formatHistoryFrom(entry),
            entry.oldVenue,
          ),
        ),
        _buildHistoryLine(
          context,
          label: 'To:',
          child: side(
            DefenseService.formatHistoryTo(entry),
            entry.newVenue,
          ),
        ),
        const SizedBox(height: 4),
        _buildHistoryLine(
          context,
          label: 'Reason:',
          child: Text(entry.reason, style: textStyle),
        ),
        _buildHistoryLine(
          context,
          label: 'Changed:',
          child: Text(
            DefenseService.formatHistoryCreatedAt(entry),
            style: mutedStyle,
          ),
        ),
      ],
    );
  }

  /// Opens the dialog with the full list of schedule changes.
  Future<void> _showHistoryDialog(BuildContext context) async {
    // The height comes from the card's own context, not from the dialog's
    // context. The screen size is read before the dialog opens, so the
    // dialog never has to look it up from the inside.
    final screenHeight = MediaQuery.sizeOf(context).height;

    return showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StreamBuilder<List<DefenseHistoryEntry>>(
          stream: historyStream,
          builder: (context, snapshot) {
            final entries = snapshot.data ?? const <DefenseHistoryEntry>[];

            return AlertDialog(
              title: Text(
                entries.isNotEmpty
                    ? 'Schedule changes (Rescheduled)'
                    : 'Schedule changes',
              ),
              content: _buildHistoryContent(context, snapshot, screenHeight),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Close'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// The body of the history dialog. It shows the spinner, the error, the
  /// empty message, or the list of changes.
  Widget _buildHistoryContent(
    BuildContext context,
    AsyncSnapshot<List<DefenseHistoryEntry>> snapshot,
    double screenHeight,
  ) {
    if (snapshot.hasError) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Something went wrong. Please try again.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
            ),
          ),
          DebugErrorDetails(
            error: snapshot.error,
            textAlign: TextAlign.center,
          ),
        ],
      );
    }

    if (snapshot.connectionState == ConnectionState.waiting) {
      return const SizedBox(
        height: 100,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final entries = snapshot.data ?? const <DefenseHistoryEntry>[];

    if (entries.isEmpty) {
      return const SizedBox(
        height: 60,
        child: Center(child: Text('No schedule changes.')),
      );
    }

    // The height is limited so a long list scrolls inside the dialog
    // instead of pushing it off the screen.
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: screenHeight * 0.6),
      child: SizedBox(
        width: double.maxFinite,
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: entries.length,
          separatorBuilder: (_, _) => const Divider(height: 24),
          itemBuilder: (_, index) {
            return _buildHistoryEntry(context, entries[index]);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: StreamBuilder<DefenseSchedule?>(
          stream: scheduleStream,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Something went wrong. Please try again.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  DebugErrorDetails(
                    error: snapshot.error,
                    textAlign: TextAlign.start,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: onLogout,
                    child: const Text('Logout'),
                  ),
                ],
              );
            }

            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              );
            }

            final schedule = snapshot.data;
            final isPast = schedule != null &&
                schedule.dateTime.isBefore(DateTime.now());

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Defense Schedule',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (schedule != null) ...[
                      _buildBadge(
                        context,
                        isPast ? 'Past' : 'Upcoming',
                        background: isPast
                            ? Colors.grey.shade200
                            : Colors.blue.shade100,
                        foreground: isPast
                            ? Colors.grey.shade900
                            : Colors.blue.shade900,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                if (schedule == null)
                  Text(
                    'No defense scheduled',
                    style: Theme.of(context).textTheme.bodyLarge,
                  )
                else ...[
                  Text(
                    DefenseService.formatScheduleDateTime(
                      schedule.dateTime,
                    ),
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 4),
                  _buildVenueRow(context, schedule.venue),
                ],
                if (schedule == null && onAddSchedule != null) ...[
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: onAddSchedule,
                    child: const Text('Add Defense Schedule'),
                  ),
                ],
                if (schedule != null && onReschedule != null) ...[
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => onReschedule!(schedule),
                    child: const Text('Reschedule'),
                  ),
                ],
                if (schedule != null) ...[
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: () => _showHistoryDialog(context),
                    child: const Text('View schedule history'),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
