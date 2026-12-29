import 'package:call_record_m/library.dart';
import 'package:call_record_m/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> calls;
  late Map<String, Object> data;

  setUp(() {
    calls = [];
    data = {
      'contacts': true,
      'folder': true,
      'groups': {
        '示例组': ['a'],
      },
      'active': '小米',
      'default': '小米',
      'path': 'primary:MIUI/sound_recorder/call_rec',
      'profiles': ['小米'],
      'pattern': '()(.+)',
      'people': [
        {
          'id': 'a',
          'key': 'key-a',
          'name': '示例甲',
          'numbers': ['61001'],
        },
        {
          'id': 'b',
          'key': 'key-b',
          'name': '示例乙',
          'numbers': ['61002'],
        },
      ],
      'files': [
        {
          'name': 'sample.mp3',
          'version': 'v1',
          'modified': 100,
          'bytes': 18,
          'status': 'delete',
          'ticket': 'delete:v1',
          'person': 'a',
        },
        {
          'name': 'protected.mp3',
          'version': 'v2',
          'modified': 100,
          'bytes': 23,
          'status': 'archived',
          'person': 'b',
        },
      ],
      'remove': ['key-a'],
      'retain': ['key-b'],
      'days': 30,
      'minute': 180,
      'last': 0,
      'backup': 0,
      'deleted': 1,
      'moved': 0,
      'failed': 0,
    };
    binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (
      call,
    ) async {
      calls.add(call);
      return data;
    });
  });
  tearDown(
    () => binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, null),
  );

  Future<void> open(WidgetTester tester, [String? tab]) async {
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    if (tab != null) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
    }
  }

  testWidgets(
    'show count above size and profile, and keep group totals distinct',
    (tester) async {
      final files = data['files'] as List<Map<String, Object>>;
      files.addAll([
        for (final _ in [1, 2]) {...files.first, 'bytes': 418744},
      ]);
      await open(tester);
      expect(find.text('4条'), findsOneWidget);
      expect(find.text('817.9KB · 小米 · 自动清理已关闭'), findsOneWidget);
      await tester.tap(find.text('联系人').last);
      await tester.pumpAndSettle();
      expect(find.text('2 人  ·  1 个分组'), findsOneWidget);
    },
  );

  testWidgets('filter recordings by group and archive', (tester) async {
    await open(tester);
    expect(find.text('示例乙'), findsOneWidget);
    await tester.tap(find.text('示例组'));
    await tester.pumpAndSettle();
    expect(find.text('示例乙'), findsNothing);
    expect(find.text('示例甲'), findsOneWidget);
    await tester.tap(find.text('永久保留'));
    await tester.pumpAndSettle();
    expect(find.text('示例乙'), findsOneWidget);
  });

  testWidgets('immediate run requires confirmation and passes preview only', (
    tester,
  ) async {
    await open(tester, '清理规则');
    expect(find.text('每天 03:00'), findsOneWidget);
    await tester.tap(find.text('立即整理'));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'clean'), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, '立即整理').last);
    await tester.pumpAndSettle();
    expect(calls.last.method, 'clean');
    expect(calls.last.arguments, ['delete:v1']);
  });

  testWidgets('whitelisted contact is locked for removal', (tester) async {
    await open(tester, '联系人');
    await tester.tap(find.text('指定删除').first);
    await tester.pumpAndSettle();
    final rows = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(rows.first.value, true);
    expect(rows.last.onChanged, isNull);
  });

  testWidgets('recover from failed scan', (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (
      call,
    ) async {
      throw PlatformException(code: 'snapshot');
    });
    await open(tester);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      bridge,
      (call) async => data,
    );
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    await tester.pumpAndSettle();
    expect(find.text('示例甲'), findsOneWidget);
  });

  testWidgets('no permission presents setup', (tester) async {
    data.addAll({
      'contacts': false,
      'folder': false,
      'people': [],
      'files': [],
    });
    await open(tester);
    expect(find.text('授权录音目录'), findsOneWidget);
    expect(find.text('读取手机联系人'), findsOneWidget);
  });
}
