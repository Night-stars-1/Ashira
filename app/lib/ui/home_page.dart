import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/ashira_state.dart';
import '../state/display_prefs.dart';
import 'approval_settings.dart';
import 'composer.dart';
import 'dialogs.dart';
import 'files.dart';
import 'session_usage.dart';
import 'sessions.dart';
import 'settings_view.dart';
import 'theme.dart';
import 'widgets.dart';
import 'terminal_view.dart';
import 'transcript.dart';
import 'workspace_image.dart';
import 'window_frame.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state, required this.onDisconnect});
  final AshiraState state;
  final VoidCallback onDisconnect;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scaffold = GlobalKey<ScaffoldState>();
  int? _shownConfirm;
  bool _filesOpen = true;
  bool get _sessionsOpen => displayPrefs.sessionsOpen;
  String _activeFile = '';

  /// 对话 or 终端. The terminal mounts on first use and then stays alive, like the web's
  /// `terminalOpened` with `unmount-on-hide="false"`; a session switch resets both.
  bool _terminal = false;
  bool _terminalOpened = false;
  String _viewSession = '';

  AshiraState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.addListener(_onState);
  }

  @override
  void dispose() {
    state.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    final request = state.confirm;
    if (request != null && request.id != _shownConfirm) {
      _shownConfirm = request.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showConfirm(context, state, request);
      });
    }
    if (state.unauthorized) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onDisconnect();
      });
    }
  }

  /// 新会话: the start page in the shown session's directory; the first message creates it.
  void _create() {
    _scaffold.currentState?.closeDrawer();
    if (state.shownId.isNotEmpty) unawaited(state.startNew());
  }

  /// 新会话's 新建项目: browse for a folder that has no sessions yet.
  Future<void> _browseDirectory() async {
    final cwd = await showProjectPicker(context, state);
    if (cwd != null) state.setNewCwd(cwd);
  }

  void _select(String id) {
    _scaffold.currentState?.closeDrawer();
    if (id != state.shownId) state.openSession(id: id);
  }

  Future<void> _action(SessionAction action, String key, String label) async {
    switch (action) {
      case SessionAction.alias:
        final alias = await askText(context, title: '设置别名', description: key, initial: label, hint: '留空则恢复目录名');
        if (alias == null) return;
        try {
          await state.client.alias(key, alias.trim());
          await state.refresh();
        } catch (error) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(error, '别名保存失败'))));
        }
      case SessionAction.rename:
        final title = await askText(context, title: '重命名会话', description: '留空则恢复为 AI 生成的标题。', initial: label, hint: '会话标题');
        if (title != null) await state.rename(key, title);
      case SessionAction.archive:
        await state.setArchived('session', key, archived: true);
      case SessionAction.archiveFolder:
        await state.setArchived('folder', key, archived: true);
    }
  }

  Future<void> _openFile(String path) async {
    _scaffold.currentState?.closeEndDrawer();
    setState(() => _activeFile = path);
    await showFileEditor(
      context,
      client: state.client,
      sessionId: state.shownId,
      cwd: state.cwd,
      path: path,
      onFiles: () => _scaffold.currentState?.openEndDrawer(),
    );
  }

  Widget _sessions({bool collapsible = false}) => SessionList(
        tree: state.tree,
        activeId: state.shownId,
        marks: SessionMarks(running: state.running, asking: state.asking, naming: state.naming),
        connected: state.connected,
        serverBehind: () => state.serverBehind,
        restartPending: state.restartPending,
        restarting: state.restarting,
        onRestart: state.restartServer,
        onSelect: _select,
        onCreate: _create,
        onSettings: () => _settings(),
        onAbout: () => _settings(tab: 'about'),
        onCollapse: collapsible ? () => setState(() => unawaited(displayPrefs.setSessionsOpen(false))) : null,
        onAction: _action,
        onFold: state.setFolded,
      );

  /// Opens settings, re-reading the server's state first so a pending restart shows there.
  void _settings({String tab = 'models'}) {
    _scaffold.currentState?.closeDrawer();
    unawaited(state.refreshServer().catchError((Object _) {}));
    showSettings(context, state, onDisconnect: widget.onDisconnect, tab: tab);
  }

  Widget? _files({bool windowButtons = false}) => state.shownId.isEmpty
      ? null
      : FilesPanel(
          key: ValueKey(state.shownId),
          client: state.client,
          sessionId: state.shownId,
          cwd: state.cwd,
          active: _activeFile,
          onOpen: _openFile,
          windowButtons: windowButtons,
        );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final wide = MediaQuery.sizeOf(context).width >= 1000;
        final hasSession = state.shownId.isNotEmpty;
        if (state.shownId != _viewSession) {
          _viewSession = state.shownId;
          _terminal = false;
          _terminalOpened = false;
        }
        final terminal = _terminal && hasSession;
        final filesShown = wide && _filesOpen && (hasSession || state.loading);
        // The window buttons end whichever header sits in the top-right corner.
        final files = _files(windowButtons: filesShown);
        // Loading clears the session ID. Reserve the same column without showing stale files.
        final desktopFiles = files ?? (filesShown ? const _LoadingFilesPanel() : null);
        final header = WindowDrag(
          child: PanelHeader(
            padding: EdgeInsets.only(right: filesShown || !customFrame ? (wide ? 24 : 4) : 0),
            children: [
              // With the sessions column shut this header owns the window's top-left corner.
              TrafficLightsSpace(normal: wide ? (_sessionsOpen ? 24 : 12) : 4, topLeft: !wide || !_sessionsOpen),
              if (!wide || !_sessionsOpen)
                IconButton(
                  tooltip: wide ? '展开会话列表' : '会话列表',
                  icon: Icon(wide ? Icons.keyboard_double_arrow_right : Icons.menu),
                  onPressed: () => wide ? setState(() => unawaited(displayPrefs.setSessionsOpen(true))) : _scaffold.currentState?.openDrawer(),
                ),
              if (!wide || !_sessionsOpen) const SizedBox(width: 4),
              if (state.naming.contains(state.shownId))
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Tooltip(message: '正在生成标题', child: SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: scheme.mutedForeground))),
                ),
              Expanded(child: Text(state.sessionName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500))),
              _ViewTabs(
                terminal: terminal,
                compact: !wide && MediaQuery.sizeOf(context).width < 640,
                terminalEnabled: hasSession,
                onSelect: (next) => setState(() {
                  _terminal = next;
                  if (next) _terminalOpened = true;
                }),
              ),
              const SizedBox(width: 4),
              IconButton(tooltip: '用量', icon: const Icon(Icons.bar_chart_rounded), onPressed: hasSession ? () => showUsage(context, state) : null),
              IconButton(
                tooltip: wide ? (_filesOpen ? '收起文件' : '展开文件') : '文件',
                icon: Icon(wide && _filesOpen ? Icons.view_sidebar : Icons.folder_open_outlined),
                onPressed: !hasSession ? null : () => wide ? setState(() => _filesOpen = !_filesOpen) : _scaffold.currentState?.openEndDrawer(),
              ),
              if (!filesShown && customFrame) ...[const SizedBox(width: 8), const SizedBox(height: 47, child: WindowButtons())],
            ],
          ),
        );
        final composer = Composer(
          key: ValueKey('composer-${state.shownId}'),
          enabled: state.connected && !state.approvalSubmitting && !state.creating,
          busy: state.busy,
          model: state.modelTitle,
          context: state.status?.context ?? 0,
          window: state.status?.window,
          error: state.error,
          onRetry: state.errorRetry && !state.busy ? state.retry : null,
          onDismissError: state.dismissError,
          returnedDraft: state.returnedDraft,
          onDraftTaken: () => state.returnedDraft = null,
          approval: !state.approvalHidden && !state.loading ? _ApprovalSelector(key: ValueKey(state.shownId), state: state) : null,
          onSend: state.send,
          onInterrupt: state.interrupt,
          onModels: () => showModelPicker(context, state),
          question: state.question,
          onAnswer: state.answer,
        );
        // 新会话: the input box sits mid-page under the directory it will start in.
        final fresh = !hasSession && !state.loading;
        final conversation = Column(children: [
          if (fresh) ...[
            const Spacer(flex: 2),
            _NewSession(
              cwd: state.cwd,
              projects: [for (final node in state.tree) (name: node.name, path: node.path)],
              onPick: state.creating ? null : state.setNewCwd,
              onBrowse: state.creating ? null : _browseDirectory,
            ),
            composer,
            const Spacer(flex: 3),
          ] else ...[
            Expanded(
              // Opening a session stays blank until its history arrives, like the web.
              child: state.loading
                  ? const SizedBox.shrink()
                  : state.blocks.isEmpty && state.activity.isEmpty
                  ? _Empty(cwd: state.cwd)
                  : WorkspaceImages(
                      uri: (path) => state.client.rawUri(state.shownId, path),
                      child: Transcript(
                        key: ValueKey(state.shownId),
                        blocks: state.blocks,
                        activity: state.activity,
                        start: state.historyStart,
                        pending: state.pendingSteer,
                        loadingEarlier: state.loadingEarlier,
                        onLoadEarlier: state.historyStart > 0 ? state.loadEarlier : null,
                        onOpenAgent: (id) => showSubagent(context, state.client, id, (path) => state.client.rawUri(state.shownId, path)),
                      ),
                    ),
            ),
            composer,
          ],
        ]);
        final chat = Column(children: [
          // Showing the terminal, its header goes dark with it: the terminal is dark in both
          // themes, so the whole column (and the phone's status bar above it) is one tone.
          if (terminal) Theme(data: SessionTerminal.darkTheme, child: Material(color: SessionTerminal.background, child: header)) else header,
          Expanded(
            child: IndexedStack(
              index: terminal ? 1 : 0,
              sizing: StackFit.expand,
              children: [
                conversation,
                if (_terminalOpened && hasSession)
                  SessionTerminal(key: ValueKey('terminal-${state.shownId}'), client: state.client, sessionId: state.shownId, active: terminal)
                else
                  const SizedBox.shrink(),
              ],
            ),
          ),
        ]);
        Widget side(Widget child, {required bool left}) => Container(
              // The right panel also holds the window buttons on custom-frame desktops.
              width: !left && customFrame ? 320 : 264,
              decoration: BoxDecoration(
                color: scheme.sidebar,
                border: Border(left: left ? BorderSide.none : BorderSide(color: scheme.border), right: left ? BorderSide(color: scheme.border) : BorderSide.none),
              ),
              child: child,
            );
        // The status bar over the terminal: its color behind the clock, light icons on it.
        final dark = terminal && !wide;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: (dark || Theme.of(context).brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(statusBarColor: Colors.transparent),
          child: Scaffold(
            key: _scaffold,
            backgroundColor: dark ? SessionTerminal.background : null,
            drawer: wide ? null : Drawer(child: _sessions()),
            endDrawer: wide || files == null ? null : Drawer(child: files),
            body: SafeArea(
              bottom: false,
              child: wide
                  ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      ClipRect(
                        child: AnimatedAlign(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.centerRight,
                          widthFactor: _sessionsOpen ? 1 : 0,
                          child: side(_sessions(collapsible: true), left: true),
                        ),
                      ),
                      Expanded(child: chat),
                      // Slides open and shut instead of popping; the panel keeps its width
                      // while the clip grows, so its contents do not reflow mid-animation.
                      if (desktopFiles != null)
                        ClipRect(
                          child: AnimatedAlign(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.centerLeft,
                            widthFactor: filesShown ? 1 : 0,
                            child: side(desktopFiles, left: false),
                          ),
                        ),
                    ])
                  : chat,
            ),
          ),
        );
      },
    );
  }
}

class _LoadingFilesPanel extends StatelessWidget {
  const _LoadingFilesPanel();

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.mutedForeground;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      WindowDrag(
        child: SizedBox(
          height: 48,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Align(alignment: Alignment.centerLeft, child: Text('正在加载文件…', style: TextStyle(fontSize: 12, color: muted))),
              ),
            ),
            const WindowButtons(),
          ]),
        ),
      ),
    ]);
  }
}

class _ApprovalSelector extends StatelessWidget {
  const _ApprovalSelector({super.key, required this.state});

  final AshiraState state;

  Future<bool> _confirmFull(BuildContext context) async {
    final id = state.shownId;
    return await showDialog<bool>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          return SmallDialog(
            title: '启用完整权限？',
            description: '此会话将跳过工具审批，允许执行危险 Shell 命令和调用未授权的 MCP 工具。这不会增加 Ashira 的系统权限。',
            actions: [
              OutlinedButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
                onPressed: state.canSetApprovalMode && state.shownId == id ? () => Navigator.of(context).pop(true) : null,
                child: const Text('启用完整权限'),
              ),
            ],
          );
        },
      ),
    ) ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final mode = state.status?.approvalMode;
    final enabled = state.canSetApprovalMode;
    return MenuAnchor(
      menuChildren: approvalMenu(context, mode, enabled ? (mode) => unawaited(state.setApprovalMode(mode, confirmFullAccess: () => _confirmFull(context))) : null),
      builder: (context, controller, _) => Tooltip(
        message: state.approvalSubmitting ? '正在切换审批模式' : '审批模式',
        child: OutlinedButton(
          onPressed: !enabled ? null : () => controller.isOpen ? controller.close() : controller.open(),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(approvalOptions[mode]?.label ?? '审批模式'),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more, size: 16),
          ]),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.cwd});
  final String cwd;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('这个目录里要做什么？', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            Text(cwd, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.mutedForeground)),
          ]),
        ),
      );
}

/// 新会话's heading over the input box, with the folder the session will start in (the
/// full path in the tooltip). Its menu lists the projects that already have sessions,
/// then 新建项目… to browse for another folder.
class _NewSession extends StatelessWidget {
  const _NewSession({required this.cwd, required this.projects, required this.onPick, required this.onBrowse});
  final String cwd;
  final List<({String name, String path})> projects;
  final void Function(String path)? onPick;
  final VoidCallback? onBrowse;

  static String _plain(String path) => path.replaceFirst(RegExp(r'[\\/]+$'), '').replaceAll('\\', '/').toLowerCase();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final folder = cwd.split(RegExp(r'[\\/]')).lastWhere((part) => part.isNotEmpty, orElse: () => cwd);
    final current = _plain(cwd);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      child: Column(children: [
        Text('要做什么？', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w500)),
        const SizedBox(height: 8),
        // The web's menu: `w-72` (288px) with `p-1`, rows `px-2 py-1.5`, icon, name, a check
        // pinned right on the current project.
        MenuAnchor(
          alignmentOffset: const Offset(0, 4),
          style: const MenuStyle(maximumSize: WidgetStatePropertyAll(Size(288, 360))),
          menuChildren: [
            if (projects.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                child: Text('项目', style: TextStyle(fontSize: 12, color: scheme.mutedForeground)),
              ),
              for (final project in projects)
                Tooltip(
                  message: project.path,
                  waitDuration: const Duration(milliseconds: 600),
                  child: _ProjectRow(
                    icon: Icons.folder_outlined,
                    label: project.name,
                    checked: _plain(project.path) == current,
                    onPressed: onPick == null ? null : () => onPick!(project.path),
                  ),
                ),
              Divider(height: 9, color: scheme.border),
            ],
            _ProjectRow(icon: Icons.create_new_folder_outlined, label: '新建项目…', onPressed: onBrowse),
          ],
          builder: (context, controller, _) => Tooltip(
            message: '$cwd\n点击更换目录',
            child: TextButton(
              onPressed: onPick == null ? null : () => controller.isOpen ? controller.close() : controller.open(),
              style: TextButton.styleFrom(foregroundColor: scheme.mutedForeground, padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.folder_outlined, size: 16),
                const SizedBox(width: 6),
                Flexible(child: Text(folder, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                const SizedBox(width: 2),
                const Icon(Icons.expand_more, size: 16),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

/// One row of 新会话's project menu, 280px wide (the web's `w-72` less `p-1`).
class _ProjectRow extends StatelessWidget {
  const _ProjectRow({required this.icon, required this.label, required this.onPressed, this.checked = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool checked;
  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.mutedForeground;
    return MenuItemButton(
      onPressed: onPressed,
      style: MenuItemButton.styleFrom(
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: SizedBox(
        width: 264,
        child: Row(children: [
          Icon(icon, size: 14, color: muted),
          const SizedBox(width: 8),
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14))),
          if (checked) ...[const SizedBox(width: 8), Icon(Icons.check, size: 14, color: muted)],
        ]),
      ),
    );
  }
}

/// The web's 对话/终端 TabsList: a muted track with the selected tab raised on the
/// background with a border. Phones show only the icons, like `max-sm:size-7`.
class _ViewTabs extends StatelessWidget {
  const _ViewTabs({required this.terminal, required this.compact, required this.terminalEnabled, required this.onSelect});
  final bool terminal, compact, terminalEnabled;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget tab(bool value, IconData icon, String label, {bool enabled = true}) {
      final selected = terminal == value;
      final color = selected ? scheme.onSurface : scheme.mutedForeground;
      return Tooltip(
        message: label,
        child: Opacity(
          opacity: enabled ? 1 : .5,
          child: MouseRegion(
            cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            child: GestureDetector(
              onTap: enabled && !selected ? () => onSelect(value) : null,
              // Only the colours animate; the size jumps when the window crosses the compact
              // width, since a fixed width cannot tween to an unbounded one.
              child: AnimatedContainer(
                key: ValueKey(compact),
                duration: const Duration(milliseconds: 150),
                height: compact ? 28 : 24,
                width: compact ? 28 : null,
                padding: compact ? null : const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? scheme.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: selected ? scheme.border : Colors.transparent),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 14, color: color),
                  if (!compact) ...[
                    const SizedBox(width: 4),
                    Text(label, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w500, color: color)),
                  ],
                ]),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: scheme.muted, borderRadius: BorderRadius.circular(radius)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        tab(false, Icons.chat_bubble_outline, '对话'),
        const SizedBox(width: 2),
        tab(true, Icons.terminal, '终端', enabled: terminalEnabled),
      ]),
    );
  }
}
