import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'editors.dart';
import 'l10n/generated/strings.dart';
import 'library.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  ThemeData theme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff336be8),
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surfaceContainerLow,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surfaceContainerLow,
        scrolledUnderElevation: 0,
        titleTextStyle: Typography.material2021().black.titleLarge!.copyWith(
          color: colors.onSurface,
          fontSize: 24,
          fontWeight: FontWeight.w700,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerLowest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
      filledButtonTheme: const FilledButtonThemeData(
        style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(72, 48))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    onGenerateTitle: (c) => c.t.appTitle,
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    theme: theme(Brightness.light),
    darkTheme: theme(Brightness.dark),
    home: const Home(),
  );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  Library? current;
  Library get lib => current!;
  Strings get t => context.t;
  int tab = 0;
  bool busy = false;
  bool failed = false;
  String query = '';
  String? group;
  int filter = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !busy &&
        ModalRoute.of(context)?.isCurrent == true) {
      load();
    }
  }

  void accept(Data data) {
    setState(() {
      current = Library(data);
      failed = false;
      if (!lib.groups.containsKey(group)) group = null;
    });
  }

  Future<bool> load([String method = 'snapshot', Object? value]) async {
    if (busy) return false;
    setState(() => busy = true);
    try {
      final result = await bridge.invokeMethod<Data>(method, value);
      if (!mounted) return false;
      accept(result!);
      if (method == 'clean') notice(context, lib.report(t));
      if (method == 'restore') {
        notice(
          context,
          t.restoreDone(lib.data['restored']!, lib.data['skipped']!),
        );
      }
      return true;
    } on PlatformException {
      if (mounted) {
        failed = true;
        notice(context, method == 'clean' ? t.backupError : t.error);
      }
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> permission(bool contacts) async {
    setState(() => busy = true);
    String? path;
    try {
      if (contacts) {
        final granted = await bridge.invokeMethod<bool>('contacts');
        if (mounted && granted != true) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(t.denied),
              action: SnackBarAction(
                label: t.settings,
                onPressed: () => bridge.invokeMethod<void>('settings'),
              ),
            ),
          );
        }
      } else {
        path = await bridge.invokeMethod<String>('pick', lib.path);
      }
    } on PlatformException {
      if (mounted) notice(context, contacts ? t.error : t.localOnly);
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (!mounted) return;
    if (path != null && path != lib.path) {
      await profile(copy: true, path: path);
    } else {
      await load();
    }
  }

  Future<void> profile({required bool copy, String? path}) async {
    final result = await Navigator.push<Data>(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileEditor(lib, copy: copy, newPath: path),
      ),
    );
    if (mounted && result != null) accept(result);
  }

  Future<void> editGroup(String? previous, [PeopleResult? result]) async {
    final running = lib.enabled;
    final saved = await load('group', {
      'previous': previous,
      'name': result?.name,
      'mode': (result?.mode ?? GroupMode.none).name,
      'members': {
        for (final id in result?.chosen ?? const <String>{})
          id: lib.people[id]!.key,
      },
    });
    if (saved && mounted && running && !lib.enabled) {
      notice(context, t.groupPaused);
    }
  }

  Future<void> policy({
    int? days,
    Set<String>? remove,
    Set<String>? retain,
  }) async {
    final keys = lib.people.values.map((p) => p.key).toSet();
    if (lib.changed &&
        !await confirm(context, t.reviewChanges, t.policyChanged, t.save)) {
      return;
    }
    if (!mounted) return;
    final protected = (retain ?? lib.retain).intersection(keys);
    await load('policy', {
      'remove': (remove ?? lib.remove)
          .intersection(keys)
          .difference(protected)
          .toList(),
      'retain': protected.toList(),
      'days': days ?? lib.days,
    });
  }

  Future<void> people(String mode, [String? name]) async {
    if (!lib.contacts) return permission(true);
    final result = await Navigator.push<PeopleResult>(
      context,
      MaterialPageRoute(builder: (_) => PeopleEditor(lib, mode, group: name)),
    );
    if (!mounted || result == null) return;
    if (mode == 'group') {
      await editGroup(name, result);
    } else {
      await policy(
        remove: mode == 'remove' ? result.chosen : null,
        retain: mode == 'retain' ? result.chosen : null,
      );
    }
  }

  Future<void> age() async {
    final key = GlobalKey<FormState>();
    int days = lib.days;
    final result = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(t.age),
        content: Form(
          key: key,
          child: Column(
            children: [
              Text(t.ageHelp),
              const SizedBox(height: 16),
              FieldLabel(t.dayInput),
              TextFormField(
                initialValue: '$days',
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(errorMaxLines: 3),
                validator: (v) {
                  final number = int.tryParse(v ?? '');
                  if (number == null || number < 0 || number > 36500) {
                    return t.range;
                  }
                  days = number;
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(t.cancel)),
          FilledButton(
            onPressed: () {
              if (key.currentState!.validate()) Navigator.pop(c, days);
            },
            child: Text(t.save),
          ),
        ],
      ),
    );
    if (mounted && result != null) await policy(days: result);
  }

  Future<void> chooseTime() async {
    final minute = lib.data['minute'] as int;
    final result = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.update),
              title: Text(t.period),
              onTap: () => Navigator.pop(c, -1),
            ),
            ListTile(
              leading: const Icon(Icons.schedule),
              title: Text(t.pickDaily),
              onTap: () => Navigator.pop(c, 1),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result < 0) {
      await load('schedule', -1);
      return;
    }
    final picked = await showTimePicker(
      context: context,
      initialTime: minute < 0
          ? const TimeOfDay(hour: 3, minute: 0)
          : TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (mounted && picked != null) {
      await load('schedule', picked.hour * 60 + picked.minute);
    }
  }

  Future<void> preview(bool enable, {bool immediate = false}) async {
    if (!await load() || !mounted) return;
    if (!lib.contacts || !lib.folder) return notice(context, t.notReady);
    if (lib.changed) return notice(context, t.changed);
    if (lib.days == 0 &&
        lib.effectiveRemove.isEmpty &&
        lib.effectiveRetain.isEmpty) {
      return notice(context, t.noRule);
    }
    if (lib.data['interrupted'] == true) return notice(context, t.resumeBackup);
    final review = lib;
    if (immediate && review.targets.isEmpty) return notice(context, t.ready);
    if (immediate) {
      if (await confirm(
            context,
            t.run,
            '${review.summary(t)}\n${t.runHelp}',
            t.run,
          ) &&
          mounted) {
        await load('clean', review.targets.map((a) => a.ticket!).toList());
      }
      return;
    }
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => Preview(review, enable: enable)),
    );
    if (ok != true || !mounted) return;
    if (enable) {
      await load('enable', true);
    } else {
      await load('clean', review.targets.map((a) => a.ticket!).toList());
    }
  }

  Widget heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget action(IconData icon, String title, String hint, VoidCallback tap) =>
      ListTile(
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title),
        subtitle: hint.isEmpty ? null : Text(hint),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: tap,
      );

  Widget setup() => Panel(
    children: [
      if (!lib.contacts)
        action(
          Icons.contact_page_outlined,
          t.permission,
          t.permissionHint,
          () => permission(true),
        ),
      if (!lib.folder)
        action(
          Icons.folder_open_rounded,
          t.folder,
          lib.path,
          () => permission(false),
        ),
    ],
  );

  Widget banner(
    String title,
    String subtitle,
    IconData icon,
    VoidCallback tap,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: tap,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 14,
          ),
          leading: Icon(icon, size: 34, color: colors.onPrimaryContainer),
          title: Text(
            title,
            style: TextStyle(
              color: colors.onPrimaryContainer,
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: TextStyle(color: colors.onPrimaryContainer),
          ),
          trailing: Icon(
            Icons.arrow_forward_rounded,
            color: colors.onPrimaryContainer,
          ),
        ),
      ),
    );
  }

  Widget browse(bool contacts) {
    final labels = [t.all, t.pending, t.archive, t.unknown];
    final rows = lib.files.where((a) {
      if (group != null && !lib.groups[group]!.contains(a.owner)) return false;
      if (!a.name.toLowerCase().contains(query.toLowerCase()) &&
          lib.people[a.owner]?.matches(query) != true) {
        return false;
      }
      return switch (filter) {
        1 => a.ticket != null,
        2 => a.status == 'archived',
        3 => a.owner == null,
        _ => true,
      };
    }).toList();
    final people = lib.people.values
        .where(
          (p) =>
              p.matches(query) &&
              (group == null || lib.groups[group]!.contains(p.id)),
        )
        .toList();
    final size = rows.fold<int>(0, (sum, a) => sum + a.size);
    final count = contacts ? people.length : rows.length;
    return ListView.builder(
      key: ValueKey(tab),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: count + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (contacts)
                banner(
                  t.group,
                  t.peopleInfo(lib.groups.length, lib.people.length),
                  Icons.groups_rounded,
                  () => this.people('group'),
                )
              else
                banner(
                  lib.folder ? t.filesInfo(rows.length) : t.setupTitle,
                  lib.folder
                      ? '${bytes(size).replaceAll(' ', '')} · ${lib.active} · ${lib.enabled ? t.enabled : t.disabled}'
                      : t.setupDesc,
                  Icons.graphic_eq_rounded,
                  () => navigate(2),
                ),
              if (!lib.contacts || (!contacts && !lib.folder)) setup(),
              if (contacts && lib.contacts)
                Panel(
                  children: [
                    action(
                      Icons.person_remove_outlined,
                      t.selected,
                      lib.countLabel(t, GroupMode.remove),
                      () => this.people('remove'),
                    ),
                    action(
                      Icons.shield_outlined,
                      t.whitelist,
                      lib.countLabel(t, GroupMode.retain),
                      () => this.people('retain'),
                    ),
                    for (final name in lib.groups.keys)
                      ListTile(
                        leading: Icon(switch (lib.mode(name)) {
                          GroupMode.none => Icons.group_outlined,
                          GroupMode.retain => Icons.shield_outlined,
                          GroupMode.remove => Icons.person_remove_outlined,
                        }),
                        title: Text(name),
                        subtitle: Text(
                          [
                            t.peopleCount(lib.groups[name]!.length),
                            lib.mode(name).label(t),
                            if (lib.staleGroups.contains(name))
                              t.staleGroupLabel,
                          ].join(' · '),
                        ),
                        onTap: () => this.people('group', name),
                        trailing: IconButton(
                          tooltip: t.forget,
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            if (await confirm(
                                  context,
                                  name,
                                  t.removeGroup,
                                  t.forget,
                                ) &&
                                mounted) {
                              await editGroup(name);
                            }
                          },
                        ),
                      ),
                    TextButton.icon(
                      onPressed: () => this.people('group'),
                      icon: const Icon(Icons.add),
                      label: Text(t.newGroup),
                    ),
                  ],
                ),
              if (contacts ? lib.contacts : lib.folder) ...[
                TextField(
                  onChanged: (v) => setState(() => query = v.trim()),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: contacts ? t.searchContacts : t.search,
                  ),
                ),
                if (!contacts || lib.groups.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: 6,
                      children: [
                        for (var j = 0; j < (contacts ? 1 : labels.length); j++)
                          ChoiceChip(
                            label: Text(labels[j]),
                            selected: group == null && filter == j,
                            onSelected: (_) => setState(() {
                              group = null;
                              filter = j;
                            }),
                          ),
                        for (final name in lib.groups.keys)
                          ChoiceChip(
                            label: Text(name),
                            selected: group == name,
                            onSelected: (v) => setState(() {
                              group = v ? name : null;
                              filter = 0;
                            }),
                          ),
                      ],
                    ),
                  ),
                if (count == 0)
                  Padding(
                    padding: const EdgeInsets.all(30),
                    child: Center(child: Text(contacts ? t.noPeople : t.empty)),
                  ),
              ],
            ],
          );
        }
        if (!contacts) {
          return AudioRow(rows[i - 1], lib.people[rows[i - 1].owner]);
        }
        final p = people[i - 1];
        final tags = [
          if (lib.effectiveRetain.contains(p.key)) t.archive,
          if (lib.effectiveRemove.contains(p.key)) t.selected,
          for (final entry in lib.groups.entries)
            if (entry.value.contains(p.id)) entry.key,
        ];
        return ListTile(
          leading: CircleAvatar(
            child: Text(p.name.characters.firstOrNull ?? '?'),
          ),
          title: Text(p.name),
          subtitle: p.numbers == p.name && tags.isEmpty
              ? null
              : Text([if (p.name != p.numbers) p.numbers, ...tags].join(' · ')),
        );
      },
    );
  }

  Widget rules() {
    final last = lib.data['last'] as int;
    final minute = lib.data['minute'] as int;
    final time = minute < 0
        ? t.period
        : t.daily(
            '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}',
          );
    final backup = lib.data['backup'] as int;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (!lib.contacts || !lib.folder) setup(),
        if (lib.changed)
          ListTile(
            title: Text(
              t.changed,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Panel(
          children: [
            SwitchListTile(
              title: Text(t.auto),
              subtitle: Text(minute < 0 ? t.autoHint : t.dailyHint),
              value: lib.enabled,
              onChanged: (on) => on ? preview(true) : load('enable', false),
            ),
            action(Icons.schedule_rounded, t.time, time, chooseTime),
            action(
              Icons.fact_check_outlined,
              t.review,
              lib.summary(t),
              () => preview(false),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: FilledButton.icon(
                icon: const Icon(Icons.cleaning_services_outlined),
                onPressed: () => preview(false, immediate: true),
                label: Text(t.run),
              ),
            ),
          ],
        ),
        heading(t.ruleLabel),
        Panel(
          children: [
            action(
              Icons.shield_outlined,
              t.whitelist,
              '${lib.countLabel(t, GroupMode.retain)} · ${t.protectHint}',
              () => people('retain'),
            ),
            action(
              Icons.person_remove_outlined,
              t.selected,
              '${lib.countLabel(t, GroupMode.remove)} · ${t.selectHint}',
              () => people('remove'),
            ),
            action(
              Icons.history_rounded,
              t.age,
              lib.days == 0 ? t.off : t.days(lib.days),
              age,
            ),
          ],
        ),
        if (last > 0)
          Panel(
            children: [
              ListTile(
                title: Text('${t.last}  ·  ${timestamp(last)}'),
                subtitle: Text(lib.report(t)),
              ),
              if (lib.data['failed'] != 0)
                ListTile(subtitle: Text(t.failedTip)),
            ],
          ),
        heading(t.backups),
        Panel(
          children: [
            ListTile(
              leading: const Icon(Icons.restore),
              title: Text(
                backup == 0
                    ? t.backupNone
                    : '${timestamp(backup)}  ·  ${bytes(lib.data['backupSize'] as int)}',
              ),
              subtitle: Text(
                lib.data['interrupted'] == true ? t.resumeBackup : t.backupHint,
              ),
            ),
            if (backup > 0)
              TextButton(
                onPressed: () async {
                  if (await confirm(
                        context,
                        t.restore,
                        t.restoreHint,
                        t.restore,
                      ) &&
                      mounted) {
                    await load('restore');
                  }
                },
                child: Text(t.restore),
              ),
          ],
        ),
        heading(t.config),
        Panel(
          children: [
            for (final name in strings(lib.data['profiles']))
              ListTile(
                leading: Icon(
                  lib.active == name
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Text(name),
                subtitle: lib.active == name ? Text(lib.path) : null,
                onTap: lib.active == name ? null : () => load('switch', name),
                trailing: name == lib.data['default']
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (await confirm(
                                context,
                                name,
                                t.removeProfile,
                                t.forget,
                              ) &&
                              mounted) {
                            await load('forget', name);
                          }
                        },
                      ),
              ),
            if (!lib.builtin)
              action(
                Icons.edit_outlined,
                t.viewProfile,
                lib.data['pattern'] as String,
                () => profile(copy: false),
              ),
            action(
              Icons.add_circle_outline,
              t.newConfig,
              t.configHelp,
              () => profile(copy: true),
            ),
            action(
              Icons.folder_open,
              t.pickOnly,
              lib.path,
              () => permission(false),
            ),
          ],
        ),
        Text(t.switchHint),
        Text(t.limit),
      ],
    );
  }

  void navigate(int i) => setState(() {
    if (i == tab) return;
    tab = i;
    group = null;
    filter = 0;
    query = '';
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text([t.recordings, t.contacts, t.rules][tab]),
      actions: [
        IconButton(
          tooltip: t.refresh,
          onPressed: busy ? null : () => load(),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          if (failed || current?.data['problem'] == true)
            ListTile(title: Text(t.problem), onTap: () => load()),
          if (current != null)
            Expanded(
              child: AbsorbPointer(
                absorbing: busy,
                child: tab == 2 ? rules() : browse(tab == 1),
              ),
            ),
        ],
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: navigate,
      destinations: [
        NavigationDestination(
          icon: const Icon(Icons.graphic_eq),
          label: t.files,
        ),
        NavigationDestination(
          icon: const Icon(Icons.people_outline_rounded),
          selectedIcon: const Icon(Icons.people),
          label: t.contacts,
        ),
        NavigationDestination(
          icon: const Icon(Icons.tune_rounded),
          label: t.rules,
        ),
      ],
    ),
  );
}
