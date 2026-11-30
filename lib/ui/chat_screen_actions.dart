part of 'chat_screen.dart';

/// 聊天页独立交互动作（语音听写、Deep Link/本地通知直达、后台宽限、附件校验与页面跳转）。
extension _ChatScreenActions on _ChatScreenState {
  void _initNativeAndNoticeHooks() {
    setNativeVoiceCallbacks(
      onResult: _handleVoiceResult,
      onError: _handleVoiceError,
      onStopped: _handleVoiceStopped,
    );
    setNativeDeepLinkCallback(_handleDeepLink);
    setBackgroundGraceExpiringHandler(
      () => unawaited(widget.controller.handleBackgroundGraceExpiring()),
    );
    final notifier = widget.controller.notifier;
    notifier.setOnNotificationTap((sid) {
      if (mounted) {
        unawaited(widget.controller.queueDeepLinkSession(sid));
      }
    });
    final initialPayload = notifier.initialPayload;
    if (initialPayload != null && initialPayload.trim().isNotEmpty) {
      unawaited(widget.controller.queueDeepLinkSession(initialPayload));
    }
    unawaited(_checkInitialDeepLink());
  }

  void _disposeNativeHooks() {
    setNativeVoiceCallbacks();
    setNativeDeepLinkCallback(null);
    setBackgroundGraceExpiringHandler(null);
    widget.controller.notifier.setOnNotificationTap(null);
  }

  void _consumeControllerNotice() {
    final notice = widget.controller.latestNoticeMessage;
    if (notice == null || notice.trim().isEmpty) return;
    widget.controller.clearLatestNotice();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(notice), duration: const Duration(seconds: 4)),
      );
    });
  }

  Widget _buildPromptSuggestionsBar(AppController ctrl) {
    final items = ctrl.activePromptSuggestions;
    if (items.isEmpty || ctrl.isSending) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.centerLeft,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (_, idx) {
          final item = items[idx];
          return ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: Icon(
              Icons.auto_awesome_outlined,
              size: 14,
              color: theme.colorScheme.primary,
            ),
            label: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () {
              _hapticSelect();
              _fillInput(item.prompt, focus: true);
            },
          );
        },
      ),
    );
  }

  Future<void> _checkInitialDeepLink() async {
    final link = await consumeInitialDeepLink();
    if (!mounted || link == null || link.trim().isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _handleDeepLink(link);
    });
  }

  void _handleDeepLink(String rawUrl) {
    if (!mounted) return;
    final parsed = parseDeepLink(rawUrl);
    if (parsed?.action == DeepLinkAction.openSession &&
        parsed?.sessionId != null) {
      unawaited(
        widget.controller.queueDeepLinkSession(
          parsed!.sessionId!,
          host: parsed.host,
        ),
      );
      return;
    }
    unawaited(
      showDeepLinkImportDialog(
        context: context,
        controller: widget.controller,
        rawUrl: rawUrl,
      ),
    );
  }

  void _handleVoiceStopped() {
    if (!mounted || !_isVoiceListening) return;
    _updateUi(() => _isVoiceListening = false);
  }

  void _handleVoiceResult(String recognized, bool isFinal) {
    if (!mounted) return;
    final clean = recognized.trim();
    if (clean.isNotEmpty) {
      final combined = _voiceBaseText.trim().isEmpty
          ? clean
          : '${_voiceBaseText.trimRight()} $clean';
      _fillInput(combined);
    }
    if (isFinal && _isVoiceListening) {
      _updateUi(() => _isVoiceListening = false);
    }
  }

  void _handleVoiceError(String err) {
    if (!mounted) return;
    if (_isVoiceListening) {
      _updateUi(() => _isVoiceListening = false);
    }
    if (err.trim().isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('语音听写：$err')),
      );
    }
  }

  Future<void> _toggleVoiceInput() async {
    if (_isVoiceListening) {
      await stopNativeVoiceInput();
      if (mounted) _updateUi(() => _isVoiceListening = false);
      return;
    }
    _voiceBaseText = _inputCtrl.text;
    try {
      final ok = await startNativeVoiceInput();
      if (!mounted) return;
      if (ok) {
        if (widget.controller.preferences.hapticEnabled) {
          HapticFeedback.lightImpact();
        }
        _updateUi(() => _isVoiceListening = true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前平台暂不支持原生端侧语音听写')),
        );
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? '无法启动语音听写：${e.code}')),
      );
    }
  }

  Future<void> _pickAttachment() async {
    final action = await showAttachmentPickerSheet(context);
    if (action == null || !mounted) return;
    if (action == ChatAttachmentAction.file) {
      try {
        final files = await pickChatFileAttachments();
        if (files.isEmpty || !mounted) return;
        final budgetErr = checkPendingAttachmentBudget(
          existingImages: _pendingImages,
          existingFiles: _pendingFiles,
          addingFiles: files,
        );
        if (budgetErr != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(budgetErr)),
          );
          return;
        }
        _updateUi(() => _pendingFiles.addAll(files));
      } on PlatformException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? '选择文件失败：${e.code}')),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('选择文件失败：$e')),
        );
      }
      return;
    }
    final source = action == ChatAttachmentAction.camera
        ? ImageSource.camera
        : ImageSource.gallery;
    try {
      final attachment = await pickChatImageAttachment(source: source);
      if (attachment == null || !mounted) return;
      final budgetErr = checkPendingAttachmentBudget(
        existingImages: _pendingImages,
        existingFiles: _pendingFiles,
        addingImages: [attachment],
      );
      if (budgetErr != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(budgetErr)),
        );
        return;
      }
      _updateUi(() => _pendingImages.add(attachment));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('获取图片失败：$e')),
      );
    }
  }

  void _openSettings() => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SettingsScreen(controller: widget.controller),
        ),
      );

  void _openUsageStats() => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => UsageStatsScreen(controller: widget.controller),
        ),
      );

  Future<void> _openBookmarks() async {
    final jumped = await Navigator.of(context).push<BookmarkedMessage>(
      MaterialPageRoute<BookmarkedMessage>(
        builder: (_) => BookmarksScreen(controller: widget.controller),
      ),
    );
    if (!mounted || jumped == null) return;
    _pendingJumpBookmark = jumped;
    if (widget.controller.activeSessionId == jumped.sessionId) {
      _tryConsumePendingBookmarkJump();
    } else {
      await widget.controller.selectSession(jumped.sessionId);
      if (mounted) _tryConsumePendingBookmarkJump();
    }
  }

  /// 打开跨会话离线全文搜索面板，命中后在当前会话直接高亮定位或跨会话切换后定位。
  void _openGlobalSearch() {
    _dismissKeyboard();
    unawaited(
      showGlobalSearchSheet(
        context: context,
        controller: widget.controller,
        onSelectHit: (sessionId, messageId) =>
            unawaited(_jumpToSessionMessage(sessionId, messageId)),
      ),
    );
  }

  /// 复用待跳定位状态，跳转到指定会话的目标消息并高亮提示。
  Future<void> _jumpToSessionMessage(
    String sessionId,
    String messageId,
  ) async {
    _pendingJumpBookmark = BookmarkedMessage(
      id: messageId,
      sessionId: sessionId,
      sessionTitle: widget.controller.sessionTitleFor(sessionId),
      text: '',
      savedAt: DateTime.now(),
    );
    if (widget.controller.activeSessionId == sessionId) {
      _tryConsumePendingBookmarkJump();
    } else {
      await widget.controller.selectSession(sessionId);
      if (mounted) _tryConsumePendingBookmarkJump();
    }
  }

  /// 将长消息顶部滚入视口上方对齐，便于从头阅读长回复。
  void _scrollToMessageTop(ChatMessage msg) {
    final key = _messageKeys[msg.id];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = key?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.05,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _openWorkspaceInspector() {
    _dismissKeyboard();
    showWorkspaceInspectorSheet(
      context: context,
      controller: widget.controller,
      onMentionFile: _applyAtFile,
    );
  }

  List<int> _findSearchMatches(List<ChatMessage> messages, String query) {
    final prefs = widget.controller.preferences;
    return matchChatMessageIndices(
      messages,
      query,
      searchThinking: prefs.showThinking,
      searchToolCalls: prefs.showToolCalls,
    );
  }

  void _scrollToMessage(List<ChatMessage> messages, int msgIndex) {
    scrollToMatchedMessage(
      scrollController: _scrollCtrl,
      messages: messages,
      msgIndex: msgIndex,
      messageKeys: _messageKeys,
      isMounted: () => mounted,
      reverse: true,
    );
  }

  void _stepSearchMatch(List<ChatMessage> messages, int delta) {
    final matches = _findSearchMatches(messages, _searchQuery);
    if (matches.isEmpty) return;
    final nextCursor = (_activeMatchCursor + delta) % matches.length;
    _updateUi(() => _activeMatchCursor = nextCursor);
    _scrollToMessage(messages, matches[nextCursor]);
  }

  void _tryConsumePendingBookmarkJump() {
    final target = _pendingJumpBookmark;
    if (target == null) return;
    if (widget.controller.activeSessionId != target.sessionId) return;
    final messages = widget.controller.activeMessages;
    if (messages.isEmpty) return;
    var idx = messages.indexWhere((m) => m.id == target.id);
    if (idx < 0 && target.text.trim().isNotEmpty) {
      final needle = target.text.trim();
      idx = messages.indexWhere((m) => m.text.trim() == needle);
    }
    _pendingJumpBookmark = null;
    if (idx < 0) return;
    final hitId = messages[idx].id;
    _highlightTimer?.cancel();
    _updateUi(() => _highlightedMessageId = hitId);
    _highlightTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted && _highlightedMessageId == hitId) {
        _updateUi(() => _highlightedMessageId = null);
      }
    });
    _scrollToMessage(messages, idx);
  }

  Future<void> _exportMarkdown() async {
    final ctrl = widget.controller;
    final md = ctrl.exportActiveSessionMarkdown();
    if (md.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前会话暂无可导出内容')),
      );
      return;
    }
    final active = ctrl.activeSession;
    final title = active != null ? ctrl.displayTitleFor(active) : 'Agy 对话导出';
    final shared = await NativeShareService.shareText(md, subject: title);
    if (!mounted) return;
    if (!shared) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已导出并复制 Markdown 到剪贴板')),
      );
    }
  }

  /// 安全重载当前会话历史：执行中跳过保护任务，完成后弹出轻提示胶囊反馈条数或错误重试。
  Future<void> _handleSafeReload() async {
    final ctrl = widget.controller;
    final sid = ctrl.activeSessionId;
    if (sid != null && ctrl.isSessionActiveOrRunning(sid)) {
      if (mounted) {
        showRefreshToast(
          context,
          message: '当前会话正在执行中，已跳过重载以保护任务不中断',
          haptic: ctrl.preferences.hapticEnabled,
        );
      }
      return;
    }
    final beforeCount = ctrl.activeMessages.length;
    await ctrl.reloadSessionHistory(null, true);
    if (!mounted) return;
    final err = ctrl.lastHistoryReloadError;
    if (err != null) {
      showRefreshToast(
        context,
        message: '同步历史失败，请稍后重试',
        isError: true,
        haptic: ctrl.preferences.hapticEnabled,
        onRetry: () => unawaited(_handleSafeReload()),
      );
      return;
    }
    final afterCount = ctrl.activeMessages.length;
    final msg = afterCount != beforeCount
        ? '历史已同步（共 $afterCount 条）'
        : '历史已是最新（共 $afterCount 条）';
    showRefreshToast(
      context,
      message: msg,
      haptic: ctrl.preferences.hapticEnabled,
    );
  }
}
