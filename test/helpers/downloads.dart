import 'dart:io';

import 'package:fl_clash/common/request.dart';
import 'package:flutter_test/flutter_test.dart';

// Dio keeps the first HttpClient even after the binding's override is lifted.
void useLoopbackDownloads() {
  final previous = HttpOverrides.current;
  HttpOverrides.global = null;
  addTearDown(() => HttpOverrides.global = previous);
  addTearDown(request.isolateDownloads());
}
