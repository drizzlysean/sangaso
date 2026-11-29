import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/booking_model.dart';
import '../../../services/booking_service.dart';

/// Shows the shared booking-status confirmation dialog.
///
/// Buttons pop the dialog's own context so the underlying booking-details page
/// is never popped by a confirmation action.
Future<bool?> showBookingStatusConfirmation({
  required BuildContext context,
  required String message,
}) {
  return showDialog<bool>(
    context: context,
    builder: (dialogCtx) => BookingStatusConfirmationDialog(message: message),
  );
}

class BookingStatusConfirmationDialog extends StatelessWidget {
  final String message;

  const BookingStatusConfirmationDialog({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(
        message,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Confirm'),
        ),
      ],
    );
  }
}

/// Runs the confirmed status update without disturbing the details page.
///
/// The page context is used only after the dialog has returned a positive
/// result. Service errors are surfaced on that same still-mounted page.
Future<void> confirmBookingStatusUpdate({
  required BuildContext context,
  required String bookingId,
  required BookingStatus status,
  required String message,
}) async {
  final confirmed = await showBookingStatusConfirmation(
    context: context,
    message: message,
  );
  if (confirmed != true || !context.mounted) return;

  try {
    await context.read<BookingService>().updateBookingStatus(
          bookingId,
          status,
        );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Updated to ${status.name}')),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }
}
