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

  testWidgets('edit a legacy group without changing individual rules', (
    tester,
  ) async {
    await open(tester, '联系人');
    await tester.tap(find.text('示例组').first);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '不设策略'))
          .selected,
      isTrue,
    );
    await tester.enterText(find.byType(TextFormField), '家人');
    await tester.tap(find.text('永久保留').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'group');
    expect(calls.last.arguments, {
      'previous': '示例组',
      'name': '家人',
      'mode': 'retain',
      'members': {'a': 'key-a'},
    });
    expect(calls.where((c) => c.method == 'policy'), isEmpty);
  });

  testWidgets('group-only removal is included in preview and enabling', (
    tester,
  ) async {
    data.addAll({
      'groupModes': {'示例组': 'remove'},
      'remove': [],
      'retain': [],
      'days': 0,
      'effectiveRemove': ['key-a'],
      'effectiveRetain': [],
    });
    await open(tester, '清理规则');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('处理预览'), findsOneWidget);
    expect(find.textContaining('指定删除 1 人 · 永久保留 0 人'), findsOneWidget);
    expect(calls.where((c) => c.method == 'enable'), isEmpty);
    await tester.tap(find.text('开启自动清理'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '开启自动清理').last);
    await tester.pumpAndSettle();
    expect(calls.last.method, 'enable');
    expect(calls.last.arguments, isTrue);
  });

  testWidgets('cancelling removal of group protection does not save', (
    tester,
  ) async {
    data['groupModes'] = {'示例组': 'retain'};
    await open(tester, '联系人');
    await tester.tap(find.text('示例组').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '指定删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'group'), isEmpty);
    expect(find.text('编辑分组'), findsOneWidget);
  });

  void smallScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 620);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  testWidgets('large group label clears the field and choices wrap', (
    tester,
  ) async {
    smallScreen(tester);
    await open(tester, '联系人');
    final group = find.text('示例组').first;
    await tester.ensureVisible(group);
    await tester.pumpAndSettle();
    await tester.tap(group);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('分组名称')).dy,
      lessThan(tester.getTopLeft(find.byType(TextFormField)).dy),
    );
    for (final option in ['不设策略', '永久保留', '指定删除']) {
      final box = tester.getRect(find.widgetWithText(ChoiceChip, option));
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(320));
    }
    await tester.showKeyboard(find.byType(TextField).first);
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('expiry label stays above focused field on narrow screens', (
    tester,
  ) async {
    smallScreen(tester);
    await open(tester, '清理规则');
    await tester.scrollUntilVisible(
      find.text('超期清理'),
      230,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('超期清理'));
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('保留天数（填 0 关闭）')).dy,
      lessThan(tester.getTopLeft(find.byType(TextFormField)).dy),
    );
    await tester.enterText(find.byType(TextFormField), '');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请输入 0 至 36500 的整数'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
