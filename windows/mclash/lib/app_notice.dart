import 'interface_strings.dart';
import 'package:flutter/material.dart';

import 'top_notice.dart';

class AppNotice {
  AppNotice._();

  static void show(BuildContext context, String message, {bool error = false}) {
    if (error) {
      showErrorNotice(context, message);
    } else {
      showTopSnackBar(context, SnackBar(content: UiText(message)));
    }
  }
}
