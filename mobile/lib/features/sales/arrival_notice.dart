import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/network_errors.dart';
import '../../data/api_client.dart';

Future<void> openArrivalNotice(
  BuildContext context,
  ApiClient api,
  int saleId,
) async {
  void say(String text) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text)),
      );
    }
  }

  try {
    final notice = await api.arrivalNotice(saleId);
    final url = '${notice['whatsapp_url'] ?? ''}';

    if (url.isEmpty) {
      throw Exception('No WhatsApp link was returned.');
    }

    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );

    if (!opened) {
      say('Could not open WhatsApp on this device.');
    }
  } catch (e) {
    say(userFacingError(e));
  }
}
