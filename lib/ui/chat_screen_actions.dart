part of 'chat_screen.dart';

/// 聊天页独立交互动作（语音听写、Deep Link 唤起、附件预算校验、导出与页面跳转）。
extension _ChatScreenActions on _ChatScreenState {
  Future<void> _checkInitialDeepLink() async {
    final link = await consumeInitialDeepLink();
    if (!mounted || link == null || link.trim().isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _handleDeepLink(link);
    });
  }

  void _handleDeepLink(String rawUrl) {
    if (!mounted) return;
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

  void _exportMarkdown() {
    final md = widget.controller.exportActiveSessionMarkdown();
    if (md.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前会话暂无可导出内容')),
      );
      return;
    }
    Clipboard.setData(ClipboardData(text: md));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已导出并复制 Markdown 到剪贴板')),
    );
  }
}
