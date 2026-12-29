import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'l10n/generated/strings.dart';

extension Labels on BuildContext {
  Strings get t => Strings.of(this);
}

const bridge = MethodChannel('recordings');
typedef Data = Map<Object?, Object?>;

Set<String> strings(Object? items) => (items as List).cast<String>().toSet();

class Person {
  Person(Data row)
    : id = row['id'] as String,
      key = row['key'] as String,
      name = row['name'] as String,
      numbers = strings(row['numbers']).join('  /  ');
  final String id, key, name, numbers;
  bool matches(String query) =>
      name.toLowerCase().contains(query.toLowerCase()) ||
      numbers.contains(query);
}

class Audio {
  Audio(Data row)
    : version = row['version'] as String,
      name = row['name'] as String,
      status = row['status'] as String,
      size = row['bytes'] as int,
      time = row['modified'] as int,
      owner = row['person'] as String?,
      ticket = row['ticket'] as String?;
  final String version, name, status;
  final String? owner, ticket;
  final int time, size;

  String label(Strings t) => switch (status) {
    'delete' => t.selected,
    'expired' => t.expired,
    'archive' => t.move,
    'archived' => t.archived,
    'protected' => t.protectedFile,
    'recent' => t.recent,
    'unknown' => t.unknown,
    _ => t.keep,
  };
}

enum GroupMode {
  none,
  retain,
  remove;

  String label(Strings t) => switch (this) {
    none => t.neutral,
    retain => t.archive,
    remove => t.selected,
  };

  String hint(Strings t) => switch (this) {
    none => t.groupNoneHint,
    retain => t.groupRetainHint,
    remove => t.groupDeleteHint,
  };
}

class Library {
  Library(this.data)
    : people = {
        for (final row in (data['people'] as List).cast<Data>())
          row['id'] as String: Person(row),
      },
      files = (data['files'] as List).cast<Data>().map(Audio.new).toList(),
      groups = (data['groups'] as Data).map(
        (k, v) => MapEntry(k as String, strings(v)),
      ),
      groupModes = ((data['groupModes'] as Data?) ?? const {}).map(
        (k, v) => MapEntry(k as String, GroupMode.values.byName(v as String)),
      ),
      staleGroups = strings(data['staleGroups'] ?? const []),
      effectiveRemove = strings(data['effectiveRemove'] ?? data['remove']),
      effectiveRetain = strings(data['effectiveRetain'] ?? data['retain']),
      remove = strings(data['remove']),
      retain = strings(data['retain']);

  final Data data;
  final Map<String, Person> people;
  final Map<String, Set<String>> groups;
  final List<Audio> files;
  final Set<String> remove,
      retain,
      effectiveRemove,
      effectiveRetain,
      staleGroups;
  final Map<String, GroupMode> groupModes;
  GroupMode mode(String? name) => groupModes[name] ?? GroupMode.none;
  late final inherited = <String, GroupMode>{
    for (final kind in [GroupMode.remove, GroupMode.retain])
      for (final entry in groups.entries)
        if (mode(entry.key) == kind)
          for (final id in entry.value) id: kind,
  };
  String countLabel(Strings t, GroupMode kind) {
    final n = kind == GroupMode.retain
        ? effectiveRetain.length
        : effectiveRemove.length;
    return groupModes.containsValue(kind) ? t.groupTotal(n) : t.peopleCount(n);
  }

  int get days => data['days'] as int;
  bool get enabled => data['enabled'] == true;
  bool get changed => data['changed'] == true;
  bool get contacts => data['contacts'] == true;
  bool get folder => data['folder'] == true;
  String get path => data['path'] as String;
  String get active => data['active'] as String;
  bool get builtin => active == data['default'];
  List<Audio> get targets => files.where((a) => a.ticket != null).toList();
  String report(Strings t) =>
      t.report(data['moved']!, data['deleted']!, data['failed']!);
  String summary(Strings t) {
    final actions = targets;
    final count = actions.where((a) => a.status == 'archive').length;
    return t.previewLabel(count, actions.length - count);
  }
}

String timestamp(int value) => value <= 0
    ? '—'
    : DateFormat(
        'yyyy-MM-dd HH:mm',
      ).format(DateTime.fromMillisecondsSinceEpoch(value));

String bytes(int value) {
  if (value < 1024) return '$value B';
  if (value < 1048576) return '${(value / 1024).toStringAsFixed(1)} KB';
  return '${(value / 1048576).toStringAsFixed(1)} MB';
}

void notice(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String message,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(c.t.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8, left: 4),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 12),
    clipBehavior: Clip.antiAlias,
    color: Theme.of(context).colorScheme.surfaceContainerLowest,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

class AudioRow extends StatelessWidget {
  const AudioRow(this.audio, this.owner, {super.key});
  final Audio audio;
  final Person? owner;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = switch (audio.status) {
      'delete' || 'expired' => colors.error,
      'archive' || 'archived' => colors.tertiary,
      _ => colors.primary,
    };
    return ListTile(
      onTap: () async {
        try {
          await bridge.invokeMethod<void>('play', audio.version);
        } on PlatformException {
          if (context.mounted) notice(context, context.t.playError);
        }
      },
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: .09),
        child: Icon(Icons.play_arrow_rounded, color: color),
      ),
      title: Row(
        children: [
          Expanded(child: Text(owner?.name ?? audio.name, softWrap: true)),
          const SizedBox(width: 6),
          Text(
            audio.label(context.t),
            style: theme.textTheme.labelMedium?.copyWith(color: color),
          ),
        ],
      ),
      subtitle: Text(
        [
          if (owner != null) audio.name,
          '${timestamp(audio.time)}  ·  ${bytes(audio.size)}',
        ].join('\n'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }
}
