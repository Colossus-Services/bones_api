// Run by `bones_api_test_utils_shared_test.dart` (see
// `shared_db_tests_base.dart`).
@TestOn('vm')
@Timeout(Duration(minutes: 5))
library;

import 'package:test/test.dart';

import 'shared_db_tests_base.dart';

void main() => runSharedDBTests('a');
