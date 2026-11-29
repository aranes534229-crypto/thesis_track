import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/defense_service.dart';
import '../services/group_service.dart';
import '../services/user_service.dart';

class DefenseFormScreen extends StatefulWidget {
  const DefenseFormScreen({
    super.key,
    required this.profile,
    required this.group,
    required this.onLogout,
    this.initialSchedule,
  });

  final UserProfile profile;
  final StudyGroup group;
  final VoidCallback onLogout;

  /// The schedule being moved. When it is set, the form reschedules the
  /// existing schedule instead of creating a new one.
  final DefenseSchedule? initialSchedule;

  @override
  State<DefenseFormScreen> createState() => _DefenseFormScreenState();
}

class _DefenseFormScreenState extends State<DefenseFormScreen> {
  late final DefenseService _defenseService;

  final TextEditingController _groupController = TextEditingController();
  final TextEditingController _dateController = TextEditingController();
  final TextEditingController _timeController = TextEditingController();
  final TextEditingController _venueController = TextEditingController();
  final TextEditingController _reasonController = TextEditingController();

  DateTime? _selectedDate;
  TimeOfDay? _selectedTime;
  bool _isSaving = false;

  bool get _isReschedule => widget.initialSchedule != null;

  @override
  void initState() {
    super.initState();
    _defenseService = DefenseService();
    _groupController.text = widget.group.name;

    final schedule = widget.initialSchedule;
    if (schedule != null) {
      // The venue is pre-filled with the original text.
      _venueController.text = schedule.venue;

      // A schedule in the past cannot be shown in the date picker, because
      // the picker refuses a date before today. The adviser has to choose a
      // new date and time in that case.
      if (!schedule.dateTime.isBefore(DateTime.now())) {
        _selectedDate = DateTime(
          schedule.dateTime.year,
          schedule.dateTime.month,
          schedule.dateTime.day,
        );
        _selectedTime = TimeOfDay(
          hour: schedule.dateTime.hour,
          minute: schedule.dateTime.minute,
        );
        _dateController.text = DateFormat('MMM d, y').format(_selectedDate!);
        _timeController.text = DateFormat('h:mm a').format(schedule.dateTime);
      }
    }
  }

  @override
  void dispose() {
    _groupController.dispose();
    _dateController.dispose();
    _timeController.dispose();
    _venueController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? today,
      firstDate: today,
      lastDate: DateTime(today.year + 5),
    );

    if (picked == null || !mounted) {
      return;
    }

    setState(() {
      _selectedDate = picked;
      _dateController.text = DateFormat('MMM d, y').format(picked);
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime ?? TimeOfDay.now(),
    );

    if (picked == null || !mounted) {
      return;
    }

    setState(() {
      _selectedTime = picked;
      _timeController.text = picked.format(context);
    });
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }

    // Only the adviser assigned to this group may add or move a schedule.
    if (widget.profile.uid != widget.group.adviserId) {
      _showMessage('Something went wrong. Please try again.');
      return;
    }

    final venue = _venueController.text.trim();
    final reason = _reasonController.text.trim();
    final date = _selectedDate;
    final time = _selectedTime;

    if (date == null || time == null || venue.isEmpty) {
      _showMessage('Please fill in all fields.');
      return;
    }

    if (_isReschedule && reason.isEmpty) {
      _showMessage('Please enter a reason for rescheduling.');
      return;
    }

    final dateTime = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );

    if (dateTime.isBefore(DateTime.now())) {
      _showMessage('The date cannot be in the past.');
      return;
    }

    final currentSchedule = widget.initialSchedule;

    if (currentSchedule != null) {
      // The schedule id is built from the venue and the exact date and time.
      // Comparing the ids catches a venue that only changed in capital
      // letters or in spacing.
      final newDefenseId = DefenseService.defenseIdFor(
        DefenseService.venueKeyFor(venue),
        dateTime,
      );

      if (newDefenseId == currentSchedule.id) {
        _showMessage('Please choose a different date, time, or venue.');
        return;
      }
    }

    setState(() {
      _isSaving = true;
    });

    try {
      if (currentSchedule != null) {
        await _defenseService.rescheduleDefense(
          groupId: widget.group.id,
          adviserId: widget.profile.uid,
          oldDefenseId: currentSchedule.id,
          venue: venue,
          dateTime: dateTime,
          reason: reason,
        );
      } else {
        await _defenseService.saveSchedule(
          groupId: widget.group.id,
          adviserId: widget.profile.uid,
          venue: venue,
          dateTime: dateTime,
        );
      }

      if (!mounted) {
        return;
      }

      // Go back to the Group Page. It shows the saved message.
      Navigator.of(context).pop(true);
      return;
    } on VenueAlreadyBookedException catch (error) {
      _showMessage(error.message);
    } on DefenseScheduleChangedException catch (error) {
      _showMessage(error.message);
    } on SameDefenseSlotException catch (error) {
      _showMessage(error.message);
    } catch (_) {
      _showMessage('Something went wrong. Please try again.');
    }

    if (mounted) {
      setState(() {
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isReschedule ? 'Reschedule Defense' : 'Defense Schedule'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _groupController,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'Group',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _dateController,
                readOnly: true,
                onTap: _pickDate,
                decoration: const InputDecoration(
                  labelText: 'Date',
                  hintText: 'Choose a date',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _timeController,
                readOnly: true,
                onTap: _pickTime,
                decoration: const InputDecoration(
                  labelText: 'Time',
                  hintText: 'Choose a time',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _venueController,
                maxLength: 60,
                decoration: const InputDecoration(
                  labelText: 'Venue',
                  hintText: 'For example Room 301',
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              if (_isReschedule) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _reasonController,
                  maxLength: 200,
                  minLines: 3,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Reason',
                    hintText: 'Why is the defense being moved?',
                    border: OutlineInputBorder(),
                    counterText: '',
                  ),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _isSaving ? null : _save,
                child: Text(
                  _isSaving
                      ? 'Saving...'
                      : (_isReschedule ? 'Reschedule Defense' : 'Save Schedule'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
