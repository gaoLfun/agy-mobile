part of 'chat_screen.dart';

/// 聊天页 v0.13.0 交互扩展（轮次大纲跳转、最近会话秒切、常用语光标占位、长粘贴胶囊还原、局部引用与语音朗读）。
extension _ChatScreenUx on _ChatScreenState {
  /// 使用 `|` 光标占位规则将常用语模板插入输入框并聚焦。
  void _insertQuickPrompt(String prompt) {
    final nextVal = applySnippetWithCursor(_inputCtrl.value, prompt);
    _inputCtrl.value = nextVal;
    unawaited(widget.controller.saveDraftForActive(nextVal.text));
    _inputFocusNode.requestFocus();
  }

  /// 引用整条助手消息并生成 `> ` Markdown 引用块填入输入框。
  void _quoteReply(ChatMessage msg) {
    final raw = msg.text.trim().isNotEmpty
        ? msg.text.trim()
        : (msg.thinking.trim().isNotEmpty ? msg.thinking.trim() : '上述回复');
    final clipped = raw.length > 220 ? '${raw.substring(0, 220)}…' : raw;
    final lines = clipped.split('\n').take(4).map((l) => '> $l').join('\n');
    final cur = _inputCtrl.text.trim();
    final next = cur.isEmpty ? '$lines\n\n' : '$lines\n\n$cur';
    _hapticSelect();
    _fillInput(next, focus: true);
  }

  /// 将纯净选字弹窗选中的片段格式化为 `> 选区\n\n` 填入输入框并聚焦。
  void _quoteSelection(String selection) {
    final trimmed = selection.trim();
    if (trimmed.isEmpty) return;
    final quoted = trimmed.split('\n').map((l) => '> $l').join('\n');
    final cur = _inputCtrl.text.trim();
    final next = cur.isEmpty ? '$quoted\n\n' : '$quoted\n\n$cur';
    _hapticSelect();
    _fillInput(next, focus: true);
  }

  /// 将用户气泡文本去重保存至常用语列表并弹出轻提示胶囊。
  Future<void> _saveAsQuickPrompt(String text) async {
    final added = await widget.controller.addQuickPrompt(text);
    if (!mounted) return;
    showRefreshToast(
      context,
      message: added ? '已存入常用语' : '该常用语已存在',
      haptic: widget.controller.preferences.hapticEnabled,
    );
  }

  /// 将折叠的长粘贴胶囊文本还原插回输入框并从待发列表移除。
  void _restoreSmartPaste(SmartPasteSnippet snippet) {
    _updateUi(() => _pendingPastes.removeWhere((p) => p.id == snippet.id));
    final cur = _inputCtrl.text;
    final nextText = cur.trim().isEmpty
        ? snippet.text
        : '${cur.trimRight()}\n${snippet.text}';
    _fillInput(nextText, focus: true);
  }

  /// 弹出最近会话秒切面板（长按左上菜单按钮触发）。
  void _openRecentSessions(AppController ctrl) {
    _dismissKeyboard();
    _hapticSelect();
    final recent = ctrl.recentSessions;
    final runningIds = <String>{
      for (final s in recent)
        if (ctrl.sessionStatusOf(s.sessionId) == SessionRunStatus.running)
          s.sessionId,
    };
    final waitingIds = <String>{
      for (final s in recent)
        if (ctrl.sessionStatusOf(s.sessionId) ==
            SessionRunStatus.waitingApproval)
          s.sessionId,
    };
    unawaited(
      showRecentSessionsSheet(
        context: context,
        recentSessions: recent,
        activeSessionId: ctrl.activeSessionId,
        runningSessionIds: runningIds,
        waitingApprovalSessionIds: waitingIds,
        draftSessionIds: ctrl.draftSessionIds,
        titleBuilder: ctrl.displayTitleFor,
        onSelectSession: (sid) => unawaited(ctrl.selectSession(sid)),
      ),
    );
  }

  /// 弹出当前会话轮次大纲目录，点击目标轮次即刻定位并短暂高亮。
  void _openConversationOutline(List<ChatMessage> messages) {
    _dismissKeyboard();
    unawaited(
      showConversationOutlineSheet(
        context: context,
        messages: messages,
        onJumpToMessageId: (messageId) =>
            _jumpToMessageInActive(messages, messageId),
      ),
    );
  }

  void _jumpToMessageInActive(List<ChatMessage> messages, String messageId) {
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    _highlightTimer?.cancel();
    _updateUi(() => _highlightedMessageId = messageId);
    _highlightTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted && _highlightedMessageId == messageId) {
        _updateUi(() => _highlightedMessageId = null);
      }
    });
    _scrollToMessage(messages, idx);
  }

  /// 切换本会话免审，由关变开时弹出 3 秒带「关闭」撤销的提示条。
  void _toggleAutoApproveWithUndo(AppController ctrl) {
    _hapticSelect();
    final wasOff = !ctrl.activeSessionAutoApprove;
    ctrl.toggleSessionAutoApprove();
    if (!wasOff || !ctrl.activeSessionAutoApprove) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('已开启本会话免审，仅放行普通工具、高危命令仍拦截'),
        duration: const Duration(seconds: 3),
        action: SnackBarAction(
          label: '关闭',
          onPressed: () {
            if (ctrl.activeSessionAutoApprove) {
              ctrl.toggleSessionAutoApprove();
            }
          },
        ),
      ),
    );
  }

  /// 将历史消息填入输入框重发；若覆盖了非空草稿，提供 3 秒「恢复原草稿」撤销条。
  void _handleEditAndResend(
    String text,
    List<ChatImageAttachment> imgs,
    List<ChatFileAttachment> files,
  ) {
    final prevDraft = _inputCtrl.text;
    final shouldOfferRestore =
        prevDraft.trim().isNotEmpty && prevDraft.trim() != text.trim();
    if (imgs.isNotEmpty || files.isNotEmpty) {
      _updateUi(() {
        if (imgs.isNotEmpty) {
          _pendingImages
            ..clear()
            ..addAll(imgs);
        }
        if (files.isNotEmpty) {
          _pendingFiles
            ..clear()
            ..addAll(files);
        }
      });
    }
    _fillInput(text, focus: true);
    if (!shouldOfferRestore) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('已填入历史消息，原草稿已暂存'),
        duration: const Duration(seconds: 3),
        action: SnackBarAction(
          label: '恢复原草稿',
          onPressed: () => _fillInput(prevDraft, focus: true),
        ),
      ),
    );
  }

  /// 从离线待发箱撤回指定条目并回填输入框继续编辑。
  void _withdrawOutboxItem(AppController ctrl, OutboxPromptItem item) {
    unawaited(ctrl.removeOutboxItem(item.id));
    _fillInput(item.text, focus: true);
  }

  /// 从会话信息卡快捷打开新建会话弹窗并在确认后创建会话。
  Future<void> _openNewSessionSheet(AppController ctrl) async {
    _dismissKeyboard();
    final selection = await showNewSessionSheet(
      context: context,
      controller: ctrl,
    );
    if (selection == null || !mounted) return;
    unawaited(
      ctrl.createNewSession(
        cwd: selection.cwd,
        additionalDirectories: selection.additionalDirectories,
      ),
    );
  }

  /// 在 48% 屏幕高度安全容器内渲染问答卡与高危审批卡，防止小屏叠加软键盘溢出。
  Widget _buildPromptOverlayCards(
    BuildContext context,
    AppController ctrl,
    String? activeSid,
    ElicitationRequestItem? elicitation,
    List<PermissionRequestItem> perms,
    int permIdx,
    PermissionRequestItem? perm,
  ) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.48,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (elicitation != null)
              ElicitationBanner(
                request: elicitation,
                hapticEnabled: ctrl.preferences.hapticEnabled,
                sourceSessionTitle: (elicitation.sessionId.isNotEmpty &&
                        elicitation.sessionId != activeSid)
                    ? ctrl.sessionTitleFor(elicitation.sessionId)
                    : null,
                onJumpToSession: (elicitation.sessionId.isNotEmpty &&
                        elicitation.sessionId != activeSid)
                    ? () => unawaited(ctrl.selectSession(elicitation.sessionId))
                    : null,
                onSubmit: (content) =>
                    ctrl.answerElicitation(elicitation, content),
                onDecline: () => ctrl.declineElicitation(elicitation),
                onCancel: () =>
                    ctrl.declineElicitation(elicitation, cancelled: true),
              ),
            if (perm != null)
              PermissionBanner(
                request: perm,
                hapticEnabled: ctrl.preferences.hapticEnabled,
                totalCount: perms.length,
                currentIndex: permIdx,
                onPrev: perms.length > 1
                    ? () => _updateUi(
                        () => _permissionCursor =
                            (permIdx - 1 + perms.length) % perms.length,
                      )
                    : null,
                onNext: perms.length > 1
                    ? () => _updateUi(
                        () => _permissionCursor = (permIdx + 1) % perms.length,
                      )
                    : null,
                sourceSessionTitle:
                    (perm.sessionId.isNotEmpty && perm.sessionId != activeSid)
                        ? ctrl.sessionTitleFor(perm.sessionId)
                        : null,
                onJumpToSession:
                    (perm.sessionId.isNotEmpty && perm.sessionId != activeSid)
                        ? () => unawaited(ctrl.selectSession(perm.sessionId))
                        : null,
                onAnswer: (optId) =>
                    ctrl.answerPermission(perm, optionId: optId),
              ),
          ],
        ),
      ),
    );
  }
}
