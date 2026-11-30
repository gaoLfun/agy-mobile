/// 弱网离线发件箱组合管理器：按会话分组管理纯文本待发提示词，支持 SQLite/内存持久化、
/// 增删清空与重连后顺序冲刷（Drain）。
library;

import 'package:flutter/foundation.dart';

import 'acp_models.dart';
import 'local_store.dart';

/// 离线发件箱组合管理器（零耦合设计，供控制器组合持有，也可独立单测）。
class OutboxManager extends ChangeNotifier {
  final LocalStore store;
  final String Function() _serverIdResolver;
  final VoidCallback? onChanged;

  final Map<String, List<OutboxPromptItem>> _bySession = {};
  int _seq = 0;
  bool _draining = false;

  OutboxManager({
    required this.store,
    String Function()? serverIdResolver,
    this.onChanged,
  }) : _serverIdResolver = serverIdResolver ?? (() => 'default');

  /// 当前是否正在执行重连冲刷。
  bool get isDraining => _draining;

  /// 全部会话累计待发送条目总数。
  int get totalCount {
    var total = 0;
    for (final list in _bySession.values) {
      total += list.length;
    }
    return total;
  }

  /// 按时间顺序返回当前服务端全部离线待发条目。
  List<OutboxPromptItem> get allItems {
    final all = <OutboxPromptItem>[
      for (final list in _bySession.values) ...list,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List.unmodifiable(all);
  }

  /// 查询指定会话的离线待发条目列表。
  List<OutboxPromptItem> outboxForSession(String? sid) {
    if (sid == null || sid.isEmpty) return const [];
    return List.unmodifiable(_bySession[sid] ?? const []);
  }

  /// 从本地存储加载当前服务端的离线发件箱记录（覆盖内存缓存）。
  Future<void> loadOutboxFromStore() async {
    final loaded = await store.loadOutboxPrompts(serverId: _serverIdResolver());
    _bySession.clear();
    for (final item in loaded) {
      if (item.sessionId.isEmpty || item.text.trim().isEmpty) continue;
      _bySession.putIfAbsent(item.sessionId, () => []).add(item);
    }
    for (final list in _bySession.values) {
      list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }
    _emitChanged();
  }

  /// 将纯文本指令加入指定会话的离线发件箱并立即持久化（空串忽略并返回 null）。
  Future<OutboxPromptItem?> enqueueOutbox(String sessionId, String text) async {
    final sid = sessionId.trim();
    final clean = text.trim();
    if (sid.isEmpty || clean.isEmpty) return null;

    final item = OutboxPromptItem(
      id: 'outbox-${DateTime.now().millisecondsSinceEpoch}-${_seq++}',
      sessionId: sid,
      text: clean,
      createdAt: DateTime.now(),
    );
    _bySession.putIfAbsent(sid, () => []).add(item);
    await _persist();
    _emitChanged();
    return item;
  }

  /// 按条目 ID 删除单条离线待发记录并持久化（未命中返回 false）。
  Future<bool> removeOutboxItem(String id) async {
    var removed = false;
    final emptyKeys = <String>[];
    for (final entry in _bySession.entries) {
      final before = entry.value.length;
      entry.value.removeWhere((item) => item.id == id);
      if (entry.value.length != before) {
        removed = true;
      }
      if (entry.value.isEmpty) {
        emptyKeys.add(entry.key);
      }
    }
    for (final k in emptyKeys) {
      _bySession.remove(k);
    }
    if (!removed) return false;
    await _persist();
    _emitChanged();
    return true;
  }

  /// 清空指定会话下的全部离线待发记录并持久化。
  Future<void> clearOutboxForSession(String sessionId) async {
    final removed = _bySession.remove(sessionId);
    if (removed == null || removed.isEmpty) return;
    await _persist();
    _emitChanged();
  }

  /// 仅清理内存状态（如切换服务端时先清空再调 `loadOutboxFromStore`）。
  void clearMemory() {
    if (_bySession.isEmpty) return;
    _bySession.clear();
    _emitChanged();
  }

  /// 按 FIFO 顺序冲刷指定会话的离线待发条目；若 `sender` 返回 false（如中途断线），立即中止并保留未发送条目。
  Future<int> drainSession(
    String sessionId, {
    required Future<bool> Function(OutboxPromptItem item) sender,
  }) async {
    if (_draining) return 0;
    final snapshot = List<OutboxPromptItem>.from(outboxForSession(sessionId));
    if (snapshot.isEmpty) return 0;

    _draining = true;
    var sentCount = 0;
    try {
      for (final item in snapshot) {
        final ok = await sender(item);
        if (!ok) break;
        sentCount++;
        await removeOutboxItem(item.id);
      }
    } finally {
      _draining = false;
    }
    return sentCount;
  }

  /// 按时间顺序冲刷全部会话的离线待发条目；若 `sender` 返回 false 则立即中止。
  Future<int> drainAll({
    required Future<bool> Function(OutboxPromptItem item) sender,
  }) async {
    if (_draining) return 0;
    final snapshot = allItems;
    if (snapshot.isEmpty) return 0;

    _draining = true;
    var sentCount = 0;
    try {
      for (final item in snapshot) {
        final ok = await sender(item);
        if (!ok) break;
        sentCount++;
        await removeOutboxItem(item.id);
      }
    } finally {
      _draining = false;
    }
    return sentCount;
  }

  Future<void> _persist() async {
    await store.saveOutboxPrompts(allItems, serverId: _serverIdResolver());
  }

  void _emitChanged() {
    onChanged?.call();
    notifyListeners();
  }
}
