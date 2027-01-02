import 'package:flutter_test/flutter_test.dart';

import '../tools/check_dart_architecture.dart';

void main() {
  test('pure domain and feature database boundaries are enforced', () {
    expect(
      boundaryViolation(
        'lib/domain/order_workflow.dart',
        'package:cloud_firestore/cloud_firestore.dart',
      ),
      isNotNull,
    );
    expect(
      boundaryViolation(
        'lib/features/admin/dashboard.dart',
        'package:cloud_firestore/cloud_firestore.dart',
      ),
      isNotNull,
    );
    expect(
      boundaryViolation(
        'lib/features/admin/dashboard.dart',
        'package:warmmemo/data/legacy/legacy_payment_service.dart',
      ),
      isNotNull,
    );
    expect(
      boundaryViolation(
        'lib/domain/order_workflow.dart',
        '../data/models/purchase.dart',
      ),
      isNull,
    );
    expect(
      boundaryViolation(
        'lib/data/services/example.dart',
        '../../features/example.dart',
      ),
      isNotNull,
    );
  });

  test('conditional exports cannot bypass the boundary', () {
    final errors = checkArchitecture({
      'lib/domain/model.dart':
          "export 'stub.dart' if (dart.library.html) 'package:flutter/widgets.dart';",
      'lib/domain/stub.dart': 'class Stub {}',
    });
    expect(errors, hasLength(1));
    expect(errors.single, contains('pure modules'));
  });

  test('codemod updates import URIs but not strings and comments', () {
    const source = '''
// import '../old.dart';
import '../old.dart' if (dart.library.html) 'package:warmmemo/old.dart';
export '../old.dart';
const text = '../old.dart';
''';
    final rewritten = rewriteImports(
      'lib/example/view.dart',
      source,
      'lib/old.dart',
      'lib/new.dart',
    );
    expect(rewritten, contains("// import '../old.dart';"));
    expect(rewritten, contains("const text = '../old.dart';"));
    expect("package:warmmemo/new.dart".allMatches(rewritten).length, 3);
  });

  test('public declaration inventory is advisory', () {
    final candidates = unusedPublicCandidates({
      'lib/a.dart': 'class Used {} class Alone {}',
      'lib/b.dart': "import 'a.dart'; final used = Used();",
    });
    expect(candidates, contains('lib/a.dart: Alone'));
    expect(candidates, isNot(contains('lib/a.dart: Used')));
  });
  test(
    'inventory uses class and enum type names and excludes private names',
    () {
      final candidates = unusedPublicCandidates({
        'lib/a.dart': '''
class Generic<T> {}
class _Private {}
enum Status { ready }
enum UnusedStatus { idle }
enum _Hidden { ready }
void helper() {}
void main() {}
void _internal() {}
''',
        'lib/b.dart': "import 'a.dart'; final status = Status.ready;",
      });
      expect(candidates, [
        'lib/a.dart: Generic',
        'lib/a.dart: UnusedStatus',
        'lib/a.dart: helper',
      ]);
    },
  );
}
