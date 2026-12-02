import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../api/client.dart';
import '../state/display_prefs.dart';
import 'theme.dart';

/// The session's terminals: a tab strip over one shell per tab, each its own
/// `/v1/sessions/{id}/terminal` connection (its own PTY on the server), like the web.
class SessionTerminal extends StatefulWidget {
  const SessionTerminal({super.key, required this.client, required this.sessionId, required this.active});
  final AshiraClient client;
  final String sessionId;

  /// Shown; focuses the current shell when it becomes visible.
  final bool active;

  @override
  State<SessionTerminal> createState() => _SessionTerminalState();

  /// The terminal is dark in either app theme, like the web's; its tab strip, status line and
  /// buttons take the dark theme too, or a light theme would put dark text on it. The home
  /// page's header and the status bar take these too while the terminal shows.
  static final darkTheme = buildTheme(Brightness.dark);
  static const background = _TerminalPaneState._background;
}

class _SessionTerminalState extends State<SessionTerminal> {
  /// The server allows 8 terminals at once across every session.
  static const _max = 8;
  var _next = 1;
  late final List<int> _tabs = [_next++];
  late int _current = _tabs.first;

  void _add() {
    if (_tabs.length >= _max) return;
    setState(() {
      _tabs.add(_next);
      _current = _next++;
    });
  }

  void _close(int id) {
    setState(() {
      final index = _tabs.indexOf(id);
      _tabs.removeAt(index);
      // The last tab closing opens a fresh shell instead of leaving the view empty.
      if (_tabs.isEmpty) _tabs.add(_next++);
      if (_current == id) _current = _tabs[index.clamp(0, _tabs.length - 1)];
    });
  }

  @override
  Widget build(BuildContext context) => Theme(data: SessionTerminal.darkTheme, child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: _TerminalPaneState._background,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 36,
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: scheme.border))),
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final (index, id) in _tabs.indexed)
              _Tab(
                label: '终端 ${index + 1}',
                selected: id == _current,
                onSelect: () => setState(() => _current = id),
                onClose: () => _close(id),
              ),
            IconButton(
              tooltip: _tabs.length >= _max ? '最多 $_max 个终端' : '新建终端',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.add, color: scheme.mutedForeground),
              onPressed: _tabs.length >= _max ? null : _add,
            ),
          ]),
        ),
        Expanded(
          child: IndexedStack(
            index: _tabs.indexOf(_current),
            sizing: StackFit.expand,
            children: [
              for (final id in _tabs)
                _TerminalPane(key: ValueKey(id), client: widget.client, sessionId: widget.sessionId, active: widget.active && id == _current),
            ],
          ),
        ),
      ]),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.selected, required this.onSelect, required this.onClose});
  final String label;
  final bool selected;
  final VoidCallback onSelect, onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.surface.withValues(alpha: .4) : Colors.transparent,
      child: InkWell(
        onTap: onSelect,
        child: Container(
          padding: const EdgeInsets.only(left: 12, right: 4),
          decoration: BoxDecoration(border: Border(right: BorderSide(color: scheme.border))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label, style: TextStyle(fontSize: 12, color: selected ? scheme.onSurface : scheme.mutedForeground)),
            IconButton(
              tooltip: '关闭$label',
              iconSize: 14,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.close, color: scheme.mutedForeground),
              onPressed: onClose,
            ),
          ]),
        ),
      ),
    );
  }
}

/// One shell over `/v1/sessions/{id}/terminal`. The server opens it only with
/// `ASHIRA_WEB_TERMINAL=1`; a refused or dropped connection shows the web's explanation.
class _TerminalPane extends StatefulWidget {
  const _TerminalPane({super.key, required this.client, required this.sessionId, required this.active});
  final AshiraClient client;
  final String sessionId;
  final bool active;

  @override
  State<_TerminalPane> createState() => _TerminalPaneState();
}

enum _Link { connecting, open, closed }

/// Android: the floating text toolbar the system draws over a selection, started by
/// MainActivity; Flutter offers the native menu only on iOS.
const _selectionMenu = MethodChannel('dev.ashira/selection');
bool get _systemSelectionMenu => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// The device's selection colors (handles, highlight), read once from the system theme.
Future<({Color handle, Color highlight})?>? _systemColors;
Future<({Color handle, Color highlight})?> _readSystemColors() async {
  final colors = await _selectionMenu.invokeMapMethod<String, int>('colors');
  final handle = colors?['handle'], highlight = colors?['highlight'];
  return handle == null || highlight == null ? null : (handle: Color(handle), highlight: Color(highlight));
}

class _TerminalPaneState extends State<_TerminalPane> {
  static const _background = Color(0xFF101012);
  static TerminalTheme _themeWith(Color selection) => TerminalTheme(
        cursor: const Color(0xFFD4D4D8),
        selection: selection,
        foreground: const Color(0xFFE4E4E7),
        background: _background,
        black: const Color(0xFF000000),
        red: const Color(0xFFCD3131),
        green: const Color(0xFF0DBC79),
        yellow: const Color(0xFFE5E510),
        blue: const Color(0xFF2472C8),
        magenta: const Color(0xFFBC3FBC),
        cyan: const Color(0xFF11A8CD),
        white: const Color(0xFFE5E5E5),
        brightBlack: const Color(0xFF666666),
        brightRed: const Color(0xFFF14C4C),
        brightGreen: const Color(0xFF23D18B),
        brightYellow: const Color(0xFFF5F543),
        brightBlue: const Color(0xFF3B8EEA),
        brightMagenta: const Color(0xFFD670D6),
        brightCyan: const Color(0xFF29B8DB),
        brightWhite: const Color(0xFFFFFFFF),
        searchHitBackground: const Color(0xFFFFFF2B),
        searchHitBackgroundCurrent: const Color(0xFF31FF26),
        searchHitForeground: const Color(0xFF000000),
      );
  static final _defaultTheme = _themeWith(const Color(0x66AEAFAD));
  TerminalTheme _theme = _defaultTheme;
  /// Selection handles take the system's accent color on Android.
  Color _handleColor = const Color(0xFFD4D4D8);

  final _focus = FocusNode();
  final _controller = TerminalController();
  final _view = GlobalKey<TerminalViewState>();
  final _scroll = ScrollController();
  /// The box the selection handles are placed in, over the terminal.
  final _overlay = GlobalKey();
  /// While a handle is dragged: the selection end that stays put.
  CellOffset? _fixed;
  /// The system selection menu is up for this pane's selection.
  bool _menu = false;
  /// The pane the menu's buttons act on; one menu shows at a time.
  static _TerminalPaneState? _menuOwner;
  late Terminal _terminal = _newTerminal();
  WebSocket? _socket;
  StreamSubscription<Object?>? _incoming;
  _Link _link = _Link.connecting;
  String _error = '';
  String _sizeSent = '';
  // PTY output arrives as raw bytes; a multi-byte character can straddle two frames.
  final _decoder = const Utf8Decoder(allowMalformed: true);
  ByteConversionSink? _utf8;

  Terminal _newTerminal() => Terminal(
        maxLines: 5000,
        onOutput: (data) {
          final socket = _socket;
          if (socket == null || _link != _Link.open) return;
          final bytes = utf8.encode(data);
          // The server reads at most 64 KiB per frame; stay well under it like the web.
          for (var start = 0; start < bytes.length; start += 16384) {
            socket.add(bytes.sublist(start, (start + 16384).clamp(0, bytes.length)));
          }
        },
        onResize: (cols, rows, _, _) => _sendSize(),
      );

  @override
  void initState() {
    super.initState();
    _controller.addListener(_selectionChanged);
    if (_systemSelectionMenu) {
      (_systemColors ??= _readSystemColors()).then((colors) {
        if (colors == null || !mounted) return;
        setState(() {
          _theme = _themeWith(colors.highlight);
          _handleColor = colors.handle;
        });
      }, onError: (_) {});
    }
    _connect();
  }

  @override
  void didUpdateWidget(_TerminalPane old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active && _link == _Link.open) _focus.requestFocus();
    if (!widget.active) _hideMenu();
  }

  @override
  void dispose() {
    _hideMenu();
    if (_menuOwner == this) {
      _menuOwner = null;
      _selectionMenu.setMethodCallHandler(null);
    }
    _close();
    _controller.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// A tap clears the selection; the menu over it goes too.
  void _selectionChanged() {
    if (_menu && _controller.selection == null) _hideMenu();
  }

  void _hideMenu() {
    if (!_menu) return;
    _menu = false;
    _selectionMenu.invokeMethod('hide');
  }

  /// Shows the system menu over the selection, or moves it there when it is already up.
  void _showMenu() {
    final range = _controller.selection?.normalized;
    final view = _view.currentState;
    if (!_systemSelectionMenu || !mounted || !widget.active || range == null || view == null) return;
    final box = view.renderTerminal;
    final cell = box.cellSize;
    final from = box.getOffset(range.begin), to = box.getOffset(range.end);
    final local = (range.begin.y == range.end.y
            ? Rect.fromLTRB(from.dx, from.dy, to.dx + cell.width, to.dy + cell.height)
            : Rect.fromLTRB(0, from.dy, box.size.width, to.dy + cell.height))
        .intersect(Offset.zero & box.size);
    // Scrolled out of view: nothing to point the menu at.
    if (local.width <= 0 || local.height <= 0) return _hideMenu();
    // The menu is placed in the Android view's physical pixels.
    final rect = box.localToGlobal(local.topLeft) & local.size;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    _menuOwner = this;
    _selectionMenu.setMethodCallHandler(_menuAction);
    _menu = true;
    _selectionMenu.invokeMethod('show', {
      'text': _terminal.buffer.getText(range),
      'left': rect.left * ratio,
      'top': rect.top * ratio,
      'right': rect.right * ratio,
      'bottom': rect.bottom * ratio,
    });
  }

  Future<void> _menuAction(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      // Copy and share are done natively; paste and select all act on the terminal.
      case 'paste':
        final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        if (text != null && text.isNotEmpty) _terminal.paste(text);
      case 'selectAll':
        final buffer = _terminal.buffer;
        _controller.setSelection(buffer.createAnchor(0, 0), buffer.createAnchor(buffer.viewWidth, buffer.height - 1));
        _showMenu();
      // Closed by a button or the system (back, another app): the selection ends with it.
      case 'dismissed':
        _menu = false;
        _controller.clearSelection();
    }
  }

  /// Where [cell]'s left edge meets the bottom of its row, in the overlay's coordinates.
  Offset? _cellBottom(CellOffset cell) {
    final view = _view.currentState;
    final overlay = _overlay.currentContext?.findRenderObject() as RenderBox?;
    if (view == null || overlay == null || !overlay.hasSize) return null;
    final box = view.renderTerminal;
    if (!box.hasSize) return null;
    return overlay.globalToLocal(box.localToGlobal(box.getOffset(cell) + Offset(0, box.cellSize.height)));
  }

  /// The selection end nearest [global]: a finger on a handle sits below the text, so the
  /// point is lifted to the row above it, and rounds to the closer gap between two cells.
  CellOffset _cellAt(Offset global) {
    final box = _view.currentState!.renderTerminal;
    final cell = box.cellSize;
    final local = box.globalToLocal(global) - Offset(-cell.width / 2, cell.height / 2 + _handleSize / 2);
    final at = box.getCellOffset(local);
    // getCellOffset stops at the last column; past it the selection takes the whole row.
    return local.dx >= box.getOffset(CellOffset(_terminal.viewWidth, at.y)).dx ? CellOffset(_terminal.viewWidth, at.y) : at;
  }

  void _dragHandle(Offset global) {
    final fixed = _fixed;
    if (fixed == null) return;
    final moved = _cellAt(global);
    if (moved == fixed) return;
    final buffer = _terminal.buffer;
    _controller.setSelection(buffer.createAnchorFromOffset(fixed), buffer.createAnchorFromOffset(moved));
  }

  static const _handleSize = 22.0;
  /// The finger-sized area around each handle that answers drags (Material's 48).
  static const _handleHit = kMinInteractiveDimension;

  /// Android's teardrop handles at both ends of the selection, as the system draws them for
  /// text fields: dragging one moves that end, and the menu comes back when it lifts.
  List<Widget> _handles(BuildContext context) {
    final range = _controller.selection?.normalized;
    if (!_systemSelectionMenu || range == null) return const [];
    final start = _cellBottom(range.begin), end = _cellBottom(range.end);
    final overlay = _overlay.currentContext?.findRenderObject() as RenderBox?;
    if (start == null || end == null || overlay == null) return const [];
    final controls = materialTextSelectionControls;
    Widget handle(TextSelectionHandleType type, Offset at, CellOffset other) {
      final anchor = controls.getHandleAnchor(type, 0);
      final pad = (_handleHit - _handleSize) / 2;
      final topLeft = at - anchor - Offset(pad, pad);
      // Scrolled out of the terminal: no handle to grab.
      if (topLeft.dy + _handleHit < 0 || topLeft.dy > overlay.size.height) return const SizedBox.shrink();
      return Positioned(
        left: topLeft.dx,
        top: topLeft.dy,
        width: _handleHit,
        height: _handleHit,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => _fixed = other,
          onPanUpdate: (details) => _dragHandle(details.globalPosition),
          onPanEnd: (_) => _fixed = null,
          onPanCancel: () => _fixed = null,
          child: Padding(
            padding: EdgeInsets.all(pad),
            child: Theme(
              data: Theme.of(context).copyWith(textSelectionTheme: TextSelectionThemeData(selectionHandleColor: _handleColor)),
              child: Builder(builder: (context) => controls.buildHandle(context, type, 0)),
            ),
          ),
        ),
      );
    }
    return [
      handle(TextSelectionHandleType.left, start, range.end),
      handle(TextSelectionHandleType.right, end, range.begin),
    ];
  }

  void _close() {
    _incoming?.cancel();
    _incoming = null;
    _socket?.close();
    _socket = null;
    _utf8?.close();
    _utf8 = null;
  }

  void _sendSize() {
    final socket = _socket;
    if (socket == null || _link != _Link.open) return;
    final size = jsonEncode({'cols': _terminal.viewWidth, 'rows': _terminal.viewHeight});
    if (size == _sizeSent) return;
    socket.add(size);
    _sizeSent = size;
  }

  Future<void> _connect() async {
    if (_socket != null) return;
    _hideMenu();
    _controller.clearSelection();
    setState(() {
      // A fresh screen per connection, like the web's `terminal.reset()`.
      _terminal = _newTerminal();
      _link = _Link.connecting;
      _error = '';
      _sizeSent = '';
    });
    final base = Uri.parse(widget.client.baseUrl);
    final url = base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '/v1/sessions/${Uri.encodeComponent(widget.sessionId)}/terminal',
      queryParameters: widget.client.token.isEmpty ? null : {'token': widget.client.token},
    );
    try {
      final socket = await WebSocket.connect(url.toString());
      if (!mounted) {
        socket.close();
        return;
      }
      _socket = socket;
      final text = StringBuffer();
      _utf8 = _decoder.startChunkedConversion(_StringSink((chunk) => text.write(chunk)));
      _incoming = socket.listen(
        (data) {
          if (data is! List<int>) return;
          _utf8!.add(data);
          if (text.isEmpty) return;
          _terminal.write(text.toString());
          text.clear();
        },
        onDone: () => _closed(socket.closeReason),
        onError: (_) => _closed(null),
        cancelOnError: true,
      );
      setState(() => _link = _Link.open);
      _sendSize();
      if (widget.active) _focus.requestFocus();
    } catch (_) {
      if (mounted) _closed(null);
    }
  }

  void _closed(String? reason) {
    if (!mounted) return;
    final wasConnecting = _link == _Link.connecting;
    _close();
    setState(() {
      _error = reason != null && reason.isNotEmpty
          ? reason
          : wasConnecting
              ? '无法连接终端。请确认 API 启动时设置了 ASHIRA_WEB_TERMINAL=1。'
              : '终端连接已关闭。';
      _link = _Link.closed;
    });
  }

  /// Columns the terminal gets with wrapping off; lines that long stay on one row.
  static const _noWrapCols = 240;

  /// One cell's width for [style], measured the way the terminal itself measures it.
  static double _cellWidth(TerminalStyle style) {
    const probe = 'mmmmmmmmmm';
    final painter = TextPainter(text: TextSpan(text: probe, style: style.toTextStyle()), textDirection: TextDirection.ltr)..layout();
    final width = painter.width / probe.length;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mono = monoStyle(context);
    // Bundled CaskaydiaMono Nerd Font (pubspec `Ashira Terminal`), so prompt icons
    // (oh-my-posh, starship) render on every device, phones included.
    final style = TerminalStyle(fontSize: 13, height: 1.2, fontFamily: 'Ashira Terminal', fontFamilyFallback: [...?mono.fontFamilyFallback]);
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    // Touch: the menu hides while a finger is down (dragging the selection, a handle or
    // scrolling) and comes back over the selection once it lifts; a tap has cleared it by then.
    Widget view() => Listener(
          onPointerDown: (event) {
            if (event.kind == PointerDeviceKind.touch) _hideMenu();
          },
          onPointerUp: (event) {
            if (event.kind == PointerDeviceKind.touch && _controller.selection != null) Future(_showMenu);
          },
          child: Stack(key: _overlay, clipBehavior: Clip.hardEdge, children: [
            Positioned.fill(
              child: TerminalView(
                _terminal,
                key: _view,
                controller: _controller,
                scrollController: _scroll,
                focusNode: _focus,
                theme: _theme,
                padding: padding,
                textStyle: style,
                cursorType: TerminalCursorType.block,
              ),
            ),
            // Rebuilt when the selection changes or the terminal scrolls under it.
            ListenableBuilder(
              listenable: Listenable.merge([_controller, _scroll]),
              builder: (context, _) => Stack(clipBehavior: Clip.none, children: _handles(context)),
            ),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_link != _Link.open)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            Expanded(child: Text(_link == _Link.connecting ? '连接终端中…' : _error, style: TextStyle(fontSize: 14, color: scheme.mutedForeground))),
            if (_link == _Link.closed)
              OutlinedButton(
                onPressed: _connect,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 28), padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w500)),
                child: const Text('重新连接'),
              ),
          ]),
        ),
      Expanded(
        // 设置 → 通用 → 终端: wrapping off gives the terminal a fixed wide width that scrolls
        // sideways; the terminal still sizes its rows (and tells the PTY) from what it is given.
        child: ListenableBuilder(
          listenable: displayPrefs,
          builder: (context, _) => displayPrefs.wrapTerminal
              ? view()
              : LayoutBuilder(
                  builder: (context, box) => Scrollbar(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: (_cellWidth(style) * _noWrapCols + padding.horizontal).clamp(box.maxWidth, double.infinity),
                        height: box.maxHeight,
                        child: view(),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    ]);
  }
}

class _StringSink implements Sink<String> {
  _StringSink(this._onChunk);
  final void Function(String) _onChunk;
  @override
  void add(String data) => _onChunk(data);
  @override
  void close() {}
}
