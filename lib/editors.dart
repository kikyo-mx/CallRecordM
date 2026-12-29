import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library.dart';

typedef PeopleResult = ({String name, Set<String> chosen, GroupMode mode});

class PeopleEditor extends StatefulWidget {
  const PeopleEditor(this.library, this.mode, {super.key, this.group});
  final Library library;
  final String mode;
  final String? group;

  @override
  State<PeopleEditor> createState() => _PeopleEditorState();
}

class _PeopleEditorState extends State<PeopleEditor> {
  Library get lib => widget.library;
  bool get grouping => widget.mode == 'group';
  bool get whitelist => widget.mode == 'retain';
  late GroupMode mode = lib.mode(widget.group);
  late String name = widget.group ?? '';
  late final chosen = grouping
      ? ({...?lib.groups[widget.group]}..retainWhere(lib.people.containsKey))
      : (whitelist ? lib.retain : lib.remove).intersection(
          lib.people.values.map((e) => e.key).toSet(),
        );
  String query = '';
  String? filter;
  bool selectedOnly = false;

  Future<void> save() async {
    final t = context.t;
    if (grouping) {
      if (name.trim().isEmpty) return notice(context, t.invalidName);
      if (name.trim() != widget.group && lib.groups.containsKey(name.trim())) {
        return notice(context, t.duplicate);
      }
    }
    if (grouping &&
        lib.mode(widget.group) == GroupMode.retain &&
        (mode != GroupMode.retain ||
            !chosen.containsAll(lib.groups[widget.group]!))) {
      if (!await confirm(context, t.groupSave, t.changedProtection, t.save) ||
          !mounted) {
        return;
      }
    }
    Navigator.pop(context, (name: name.trim(), chosen: chosen, mode: mode));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final people = lib.people.values
        .where(
          (p) =>
              p.matches(query) &&
              (filter == null || lib.groups[filter]!.contains(p.id)) &&
              (!selectedOnly || chosen.contains(grouping ? p.id : p.key)),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            grouping
                ? (widget.group == null ? t.newGroup : t.editGroup)
                : whitelist
                ? t.whitelist
                : t.selected,
          ),
        ),
        actions: [TextButton(onPressed: save, child: Text(t.save))],
      ),
      body: SafeArea(
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  children: [
                    if (grouping) ...[
                      FieldLabel(t.groupName),
                      TextFormField(
                        initialValue: name,
                        maxLength: 30,
                        onChanged: (v) => name = v,
                        decoration: InputDecoration(hintText: t.nameHint),
                      ),
                      FieldLabel(t.groupPolicy),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final option in GroupMode.values)
                              ChoiceChip(
                                label: Text(option.label(t)),
                                selected: mode == option,
                                onSelected: (_) =>
                                    setState(() => mode = option),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          mode.hint(t),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      if (lib.staleGroups.contains(widget.group))
                        Text(
                          t.reviewGroup,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      const SizedBox(height: 18),
                      FieldLabel(t.members),
                    ] else ...[
                      Text(whitelist ? t.protectHint : t.locked),
                      if (lib.inherited.isNotEmpty) Text(t.personalHint),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      onChanged: (v) => setState(() => query = v.trim()),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: t.searchContacts,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: Text(t.numberSelected(chosen.length))),
                        FilterChip(
                          label: Text(t.showSelected),
                          selected: selectedOnly,
                          onSelected: (v) => setState(() => selectedOnly = v),
                        ),
                      ],
                    ),
                    if (!grouping && lib.groups.isNotEmpty)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final key in lib.groups.keys)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(key),
                                  selected: filter == key,
                                  onSelected: (v) =>
                                      setState(() => filter = v ? key : null),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (people.isEmpty)
              SliverToBoxAdapter(child: Center(child: Text(t.noPeople)))
            else
              SliverList.builder(
                itemCount: people.length,
                itemBuilder: (context, index) {
                  final p = people[index];
                  final key = grouping ? p.id : p.key;
                  final inherited = lib.inherited[p.id];
                  final locked =
                      !grouping &&
                      !whitelist &&
                      lib.effectiveRetain.contains(key) &&
                      !chosen.contains(key);
                  final details = [
                    if (p.name != p.numbers) p.numbers,
                    if (!grouping && inherited != null)
                      t.groupSource(inherited.label(t)),
                    if (grouping &&
                        mode == GroupMode.remove &&
                        (lib.retain.contains(p.key) ||
                            lib.groups.entries.any(
                              (e) =>
                                  e.key != widget.group &&
                                  lib.mode(e.key) == GroupMode.retain &&
                                  e.value.contains(p.id),
                            )))
                      t.archive,
                  ];
                  return CheckboxListTile(
                    value: chosen.contains(key),
                    onChanged: locked
                        ? null
                        : (v) => setState(() {
                            if (v == true) {
                              chosen.add(key);
                            } else {
                              chosen.remove(key);
                            }
                          }),
                    title: Text(p.name),
                    subtitle: details.isEmpty ? null : Text(details.join('\n')),
                    secondary: locked
                        ? const Icon(Icons.shield_outlined)
                        : null,
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class ProfileEditor extends StatefulWidget {
  const ProfileEditor(
    this.library, {
    super.key,
    this.newPath,
    this.copy = false,
  });
  final Library library;
  final String? newPath;
  final bool copy;

  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  Library get lib => widget.library;
  late String path = widget.newPath ?? lib.path;
  late String name = widget.copy ? '' : lib.active;
  late String pattern = lib.data['pattern'] as String;
  bool pending = false;
  String? error;

  Future<void> pick() async {
    setState(() => pending = true);
    try {
      final result = await bridge.invokeMethod<String>('pick', path);
      if (result != null) path = result;
    } on PlatformException {
      if (mounted) error = context.t.localOnly;
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> save() async {
    final t = context.t;
    final label = name.trim();
    if (label.isEmpty) return setState(() => error = t.invalidName);
    if ((widget.copy || label != lib.active) &&
        strings(lib.data['profiles']).contains(label)) {
      return setState(() => error = t.duplicate);
    }
    setState(() => pending = true);
    try {
      final result = await bridge.invokeMethod<Data>('profile', {
        'name': label,
        'path': path,
        'pattern': pattern,
      });
      if (mounted) Navigator.pop(context, result);
    } on PlatformException {
      if (mounted) error = t.badRegex;
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(widget.copy ? t.newConfig : t.viewProfile),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            FieldLabel(t.configName),
            TextFormField(
              initialValue: name,
              enabled: widget.copy,
              onChanged: (v) => name = v,

              maxLength: 40,
            ),
            Panel(
              children: [
                ListTile(
                  title: Text(t.path),
                  subtitle: Text(path),
                  trailing: const Icon(Icons.folder_open),
                  onTap: pending ? null : pick,
                ),
              ],
            ),
            FieldLabel(t.regex),
            TextFormField(
              initialValue: pattern,
              onChanged: (v) => pattern = v,
              autocorrect: false,
              enableSuggestions: false,
              minLines: 3,
              maxLines: 7,
            ),
            const SizedBox(height: 12),
            Text(t.regexHelp),
            const SizedBox(height: 16),
            Text(t.switchHint),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 24),
            FilledButton(onPressed: pending ? null : save, child: Text(t.save)),
          ],
        ),
      ),
    );
  }
}

class Preview extends StatelessWidget {
  const Preview(this.lib, {super.key, required this.enable});
  final Library lib;
  final bool enable;
  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final files = lib.targets;
    final action = enable ? t.enable : t.run;
    final message = enable ? t.enableHelp : t.runHelp;
    return Scaffold(
      appBar: AppBar(title: Text(t.preview)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: files.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return Panel(
                      children: [
                        ListTile(
                          title: Text(lib.summary(t)),
                          subtitle: Text(
                            '${lib.path}\n${t.ruleSummary(lib.effectiveRemove.length, lib.effectiveRetain.length)}\n${t.age} · ${lib.days == 0 ? t.off : t.days(lib.days)}',
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(message),
                        ),
                        if (files.isEmpty) ListTile(title: Text(t.ready)),
                      ],
                    );
                  }
                  final audio = files[i - 1];
                  return AudioRow(audio, lib.people[audio.owner]);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                onPressed: !enable && files.isEmpty
                    ? null
                    : () async {
                        if (await confirm(
                              context,
                              action,
                              '${lib.summary(t)}\n$message',
                              action,
                            ) &&
                            context.mounted) {
                          Navigator.pop(context, true);
                        }
                      },
                child: Text(action),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
