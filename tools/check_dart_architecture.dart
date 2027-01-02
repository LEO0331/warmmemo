import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

Iterable<StringLiteral> importUris(CompilationUnit unit) sync* {
  for (final directive in unit.directives) {
    if (directive is NamespaceDirective) {
      yield directive.uri;
      for (final configuration in directive.configurations) {
        yield configuration.uri;
      }
    }
  }
}

String? localTarget(String source, String raw) {
  if (raw.startsWith('package:warmmemo/')) {
    final relative = raw.substring('package:warmmemo/'.length);
    return Uri.parse('/lib/').resolve(relative).path.substring(1);
  }
  final uri = Uri.parse(raw);
  if (uri.hasScheme || uri.hasAuthority || raw.startsWith('/')) {
    return null;
  }
  return Uri.parse('/$source').resolveUri(uri).path.substring(1);
}

bool _pure(String path) =>
    path.startsWith('lib/domain/') ||
    path.startsWith('lib/core/data/') ||
    const {
      'lib/data/models/order_contract.dart',
      'lib/data/models/purchase.dart',
      'lib/data/models/vendor.dart',
      'lib/data/models/material_catalog.dart',
      'lib/data/models/cyber_skill.dart',
      'lib/data/services/payment_service.dart',
      'lib/features/final_countdown/financial_footing_model.dart',
      'lib/features/admin/models/weekly_funnel.dart',
      'lib/core/utils/input_guard.dart',
    }.contains(path);

String? boundaryViolation(String source, String raw) {
  final target = localTarget(source, raw);
  if (target != null) {
    if (!target.startsWith('lib/')) return 'import escapes lib';
    if (target.startsWith('lib/data/legacy/') &&
        !source.startsWith('lib/data/legacy/')) {
      return 'legacy payment adapters are not production dependencies';
    }
    if (_pure(source) && !_pure(target)) {
      return 'pure modules cannot import infrastructure or UI';
    }
    if (source.startsWith('lib/core/data/') &&
        !target.startsWith('lib/core/data/')) {
      return 'shared data primitives cannot depend on application modules';
    }
    if (source.startsWith('lib/data/') &&
        (target.startsWith('lib/features/') ||
            target.startsWith('lib/core/widgets/') ||
            target.startsWith('lib/core/layout/') ||
            target.startsWith('lib/core/theme/'))) {
      return 'data layer cannot depend on feature UI';
    }
    if (source.startsWith('lib/data/models/') &&
        !target.startsWith('lib/data/models/')) {
      return 'data models cannot depend on service or repository layers';
    }
    if (source.startsWith('lib/data/services/') &&
        target.startsWith('lib/data/repositories/')) {
      return 'services cannot depend on repositories';
    }
    if (source.contains('/controllers/') &&
        target.startsWith('lib/features/') &&
        !target.contains('/models/') &&
        !target.contains('/controllers/')) {
      return 'controllers cannot depend on feature widgets';
    }
    return null;
  }
  if (source.startsWith('lib/features/') &&
      raw.startsWith('package:cloud_firestore/')) {
    return 'feature modules must access Firestore through data services';
  }
  if (_pure(source) &&
      !const {
        'dart:async',
        'dart:collection',
        'dart:convert',
        'dart:core',
        'dart:math',
        'dart:typed_data',
      }.contains(raw)) {
    return 'pure modules cannot import external or platform libraries';
  }
  if (!raw.startsWith('package:') && !raw.startsWith('dart:')) {
    return 'unsupported import URI';
  }
  return null;
}

CompilationUnit _unit(String path, String source) =>
    parseString(content: source, path: path, throwIfDiagnostics: false).unit;

List<String> checkArchitecture(Map<String, String> sources) {
  final errors = <String>[];
  for (final entry in sources.entries) {
    final unit = _unit(entry.key, entry.value);
    final literals = <StringLiteral>[
      ...importUris(unit),
      for (final directive in unit.directives)
        if (directive is PartDirective) directive.uri,
    ];
    for (final literal in literals) {
      final raw = literal.stringValue;
      if (raw == null) {
        errors.add('${entry.key}: nonliteral directive URI');
        continue;
      }
      final violation = boundaryViolation(entry.key, raw);
      if (violation != null) {
        errors.add('${entry.key}: $raw — $violation');
      }
      final target = localTarget(entry.key, raw);
      if (target != null && !sources.containsKey(target)) {
        errors.add('${entry.key}: missing local dependency $target');
      }
    }
  }
  return errors;
}

/// Only AST import/export URI literals are edited; comments and strings stay
/// untouched. Relative and package imports, including conditions, are resolved.
String rewriteImports(
  String path,
  String source,
  String oldTarget,
  String newTarget,
) {
  if (!newTarget.startsWith('lib/') || !newTarget.endsWith('.dart')) {
    throw ArgumentError('New target must be a library Dart file');
  }
  final edits = importUris(_unit(path, source)).where((literal) {
    final value = literal.stringValue;
    return value != null && localTarget(path, value) == oldTarget;
  }).toList()..sort((a, b) => b.offset.compareTo(a.offset));
  var result = source;
  for (final edit in edits) {
    result = result.replaceRange(
      edit.offset,
      edit.end,
      "'package:warmmemo/${newTarget.substring(4)}'",
    );
  }
  return result;
}

Map<String, String> _readDartFiles(List<String> roots) {
  final result = <String, String>{};
  for (final root in roots) {
    final directory = Directory(root);
    if (!directory.existsSync()) continue;
    for (final entity in directory.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File && entity.path.endsWith('.dart')) {
        result[entity.path.replaceAll('\\', '/')] = entity.readAsStringSync();
      }
    }
  }
  return result;
}

/// A conservative inventory: names with no token reference in another
/// production library are candidates, not proven unreachable declarations.
List<String> unusedPublicCandidates(Map<String, String> sources) {
  final units = {
    for (final entry in sources.entries)
      entry.key: _unit(entry.key, entry.value),
  };
  final uses = <String, Set<String>>{};
  for (final entry in units.entries) {
    var token = entry.value.beginToken;
    while (!token.isEof) {
      uses.putIfAbsent(token.lexeme, () => <String>{}).add(entry.key);
      final next = token.next;
      if (next == null || identical(token, next)) break;
      token = next;
    }
  }
  final candidates = <String>[];
  for (final entry in units.entries) {
    for (final declaration in entry.value.declarations) {
      final String name;
      if (declaration is ClassDeclaration) {
        name = declaration.namePart.typeName.lexeme;
      } else if (declaration is EnumDeclaration) {
        name = declaration.namePart.typeName.lexeme;
      } else if (declaration is FunctionDeclaration) {
        name = declaration.name.lexeme;
      } else {
        continue;
      }
      if (name.startsWith('_') || name == 'main') continue;
      if (!(uses[name] ?? const <String>{}).any((path) => path != entry.key)) {
        candidates.add('${entry.key}: $name');
      }
    }
  }
  return candidates..sort();
}

void main(List<String> args) {
  final sources = _readDartFiles(['lib']);
  if (sources.isEmpty) {
    stderr.writeln('Run from the WarmMemo repository root.');
    exitCode = 1;
    return;
  }
  if (args.isNotEmpty && args.first == '--rewrite-imports') {
    if (args.length < 3 ||
        args.length > 4 ||
        (args.length == 4 && args[3] != '--apply') ||
        !sources.containsKey(args[2])) {
      stderr.writeln(
        'Usage: --rewrite-imports lib/old.dart lib/new.dart [--apply]',
      );
      exitCode = 1;
      return;
    }
    final all = _readDartFiles([
      'lib',
      'test',
      'patrol_test',
      'integration_test',
      'tools',
    ]);
    for (final entry in all.entries) {
      final rewritten = rewriteImports(
        entry.key,
        entry.value,
        args[1],
        args[2],
      );
      if (rewritten == entry.value) continue;
      stdout.writeln(
        '${args.length == 4 ? 'Updated' : 'Would update'} ${entry.key}',
      );
      if (args.length == 4) File(entry.key).writeAsStringSync(rewritten);
    }
    return;
  }
  if (args.isNotEmpty) {
    stderr.writeln('Unexpected arguments.');
    exitCode = 1;
    return;
  }
  final errors = checkArchitecture(sources);
  for (final error in errors) {
    stderr.writeln(error);
  }
  stdout.writeln(
    'Checked ${sources.length} Dart libraries; ${errors.length} violations.',
  );
  stdout.writeln('Public declaration review candidates (not a failure):');
  for (final candidate in unusedPublicCandidates(sources)) {
    stdout.writeln(candidate);
  }
  if (errors.isNotEmpty) exitCode = 1;
}
