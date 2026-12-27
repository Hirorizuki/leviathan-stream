part of '../stream_player_screen.dart';

extension _StreamPlayerEngine on _StreamPlayerScreenState {
  bool get _nearEof => _duration.inSeconds > 30 &&
      _duration.inSeconds - _position.inSeconds <= 2;

  void _startDemoFallbackTicker() {
    _demoClockTimer?.cancel();
    _demoClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_activeStreamData?.isDemoFallback != true) return;
      if (_videoController != null || _usingWebEmbed) return;
      if (!_isPlaying || _isSwitchingResolution || _streamErrorMessage != null) {
        return;
      }
      final nextSec = _position.inSeconds + 1;
      if (nextSec >= _duration.inSeconds) {
        _mutate(() {
          _position = _duration;
          _isPlaying = false;
        });
        _maybeStartAutoNextCountdown();
      } else {
        _mutate(() {
          _position = Duration(seconds: nextSec);
          if (_buffered < _position + const Duration(seconds: 90)) {
            final nextBuf = (_position.inSeconds + 180).clamp(
              0,
              _duration.inSeconds,
            );
            _buffered = Duration(seconds: nextBuf);
          }
        });
        _maybeStartAutoNextCountdown();
        _persistProgressToFirestore();
      }
    });
  }

  List<StreamServerOption> _orderedMirrorsForQuality(
    EpisodeStreamData data,
    String quality, {
    bool includeOtherQualitiesAsLastResort = true,
  }) {
    final matching = data.servers
        .where((s) => s.url.trim().isNotEmpty && s.quality == quality)
        .toList(growable: false);
    final freshMatching = matching
        .where((s) => !_failedMirrorIds.contains(s.id))
        .toList(growable: false);
    final primaryPool = freshMatching.isNotEmpty ? freshMatching : matching;

    final sortedPrimary = List<StreamServerOption>.from(primaryPool)
      ..sort((a, b) {
        if (a.isDirectVideo != b.isDirectVideo) {
          return a.isDirectVideo ? -1 : 1;
        }
        return 0;
      });

    if (!includeOtherQualitiesAsLastResort) {
      return sortedPrimary;
    }

    final others = data.servers
        .where(
          (s) =>
              s.url.trim().isNotEmpty &&
              s.quality != quality &&
              !_failedMirrorIds.contains(s.id),
        )
        .toList(growable: false);
    return <StreamServerOption>[...sortedPrimary, ...others];
  }

  StreamServerOption? _decoderFallback(Object? error) {
    if (_session.tried720p || _selectedQuality != '1080p' ||
        _playingOfflineFile || ref.read(isOfflineProvider) ||
        NetworkSecurityService.liveStatus.value.isBlocked) {
      return null;
    }
    final description = error?.toString().toLowerCase() ?? '';
    if (!RegExp(r'mediacodec|decoder|decoding[_ ]failed|format_exceeds_capabilities')
        .hasMatch(description)) {
      return null;
    }
    final lower = _activeStreamData?.servers.where((s) =>
        s.quality == '720p' && s.isDirectVideo && s.url.trim().isNotEmpty &&
        !_failedMirrorIds.contains(s.id)).firstOrNull;
    if (lower != null) _session.tried720p = true;
    return lower;
  }

  Future<bool> _tryAutoFailoverMirror({required String reason, String? error}) async {
    if (!mounted || _autoSwitchingMirror) return false;
    final data = _activeStreamData;
    if (data == null || data.isDemoFallback) return false;
    if (ref.read(isOfflineProvider)) return false;

    if (_selectedServerId.isNotEmpty) {
      _failedMirrorIds.add(_selectedServerId);
    }

    final lower = _decoderFallback(error);
    if (lower != null) {
      _autoSwitchingMirror = true;
      try {
        final switched = await _fallbackToAlternateMirror(
          [lower], seekTo: _position, keepCurrentPlaying: false,
        );
        if (switched && mounted && !_handedOffToPip) {
          showLeviathanToast(context, message: 'Decoder 1080p bermasalah · Beralih ke 720p');
        }
        return switched;
      } finally {
        _autoSwitchingMirror = false;
      }
    }

    final candidates = _orderedMirrorsForQuality(
      data,
      _selectedQuality,
      includeOtherQualitiesAsLastResort: false,
    ).where((s) => !_failedMirrorIds.contains(s.id)).toList(growable: false);

    if (candidates.isEmpty) return false;

    final nextMirror = candidates.first;
    _autoSwitchingMirror = true;
    _bufferStallTimer?.cancel();
    _bufferStallTimer = null;

    if (kDebugMode) {
      debugPrint(
        '[Leviathan] Auto-failover mirror ($reason): $_selectedServerId -> ${nextMirror.id} (${nextMirror.quality})',
      );
    }

    try {
      final prevServerId = _selectedServerId;
      _selectedServerId = nextMirror.id;
      _loadedStreamKey =
          '${data.episodeId}|${nextMirror.id}|${nextMirror.quality}';
      final switched = nextMirror.isDirectVideo
          ? await _initializeNativeVideo(
              networkUrl: nextMirror.url.trim(),
              headers: nextMirror.headers,
              seekTo: _position,
              keepCurrentPlaying: _videoController != null &&
                  _videoController!.value.isInitialized &&
                  !_videoController!.value.hasError,
              fallbackServers: candidates.skip(1).toList(growable: false),
            )
          : (() {
              _initializeEmbedWebView(
                nextMirror.url.trim(),
                headers: nextMirror.headers,
              );
              return true;
            })();

      if (switched && mounted) {
        showLeviathanToast(
          context,
          message: reason == 'stall'
              ? 'Jalur lambat · Beralih otomatis ke sumber lain'
              : 'Beralih otomatis ke sumber cadangan',
          icon: LucideIcons.zap,
          tone: LeviathanToastTone.info,
        );
        return true;
      } else if (!switched) {
        _selectedServerId = prevServerId;
      }
      return false;
    } finally {
      _autoSwitchingMirror = false;
    }
  }

  void _onVideoControllerTick() {
    final vc = _videoController;
    if (vc == null || !mounted) return;
    final val = vc.value;
    if (val.hasError) {
      _bufferStallTimer?.cancel();
      _bufferStallTimer = null;
      if (_nearEof) {
        vc.removeListener(_onVideoControllerTick);
        _videoController = null;
        unawaited(Future<void>.microtask(vc.dispose));
        _endHoldFastSpeed();
        _mutate(() {
          _isBuffering = false;
          _isPlaying = false;
          _streamErrorMessage =
              'Stream terputus di akhir episode. Ketuk Muat Ulang untuk melanjutkan.';
        });
        if (_sleepTimerMode == SleepTimerMode.endOfEpisode) {
          _session.expireSleep();
        } else {
          _persistProgressToFirestore(force: true);
          _maybeStartAutoNextCountdown();
        }
        return;
      }
      if (!_autoSwitchingMirror) {
        // Recovery disposes the controller; let its listener dispatch finish first.
        unawaited(Future<void>.microtask(() async {
          if (!mounted || _handedOffToPip || vc != _videoController ||
              !vc.value.hasError || _autoSwitchingMirror) {
            return;
          }
          final episode = _currentEpisodeId;
          final recovered = await _tryAutoFailoverMirror(
            reason: 'error', error: val.errorDescription,
          );
          if (!recovered && mounted && !_handedOffToPip && episode == _currentEpisodeId) {
            final offline = ref.read(isOfflineProvider);
            _mutate(() {
              _isBuffering = false;
              _isPlaying = false;
              _streamErrorMessage = offline
                  ? 'Anda tidak terhubung ke internet. Periksa Wi-Fi atau data seluler lalu ketuk Muat Ulang.'
                  : 'Koneksi stream terputus (${val.errorDescription ?? 'stream error'}). Ketuk Muat Ulang untuk lanjut di ${formatPlayerClock(_position)}.';
            });
          }
        }));
      }
      return;
    }

    if (_isRouteCovered && val.isPlaying) {
      unawaited(vc.pause());
      return;
    }

    // Switch mirrors automatically if playback stalls while buffering for 7 seconds.
    if (val.isBuffering &&
        val.isPlaying &&
        !_isSwitchingResolution &&
        !_autoSwitchingMirror) {
      _bufferStallTimer ??= Timer(const Duration(seconds: 7), () {
        _bufferStallTimer = null;
        final liveVc = _videoController;
        if (!mounted || liveVc == null) return;
        if (liveVc.value.isBuffering && liveVc.value.isPlaying) {
          unawaited(_tryAutoFailoverMirror(reason: 'stall'));
        }
      });
    } else if (!val.isBuffering || !val.isPlaying) {
      _bufferStallTimer?.cancel();
      _bufferStallTimer = null;
    }

    Duration maxBuf = Duration.zero;
    for (final range in val.buffered) {
      if (range.end > maxBuf) maxBuf = range.end;
    }

    _maybeCountTitle(val);

    // Track elapsed playback seconds without counting seek jumps.
    final now = DateTime.now();
    if (val.isPlaying && !val.isBuffering) {
      if (_lastWatchTickAt != null) {
        final deltaSec = now.difference(_lastWatchTickAt!).inMilliseconds / 1000.0;
        if (deltaSec >= 0.9 && deltaSec <= 5.0) {
          _pendingWatchedSeconds += deltaSec.round();
          // Detik video, supaya putar 2x tidak merugikan video pendek.
          _realWatchedSeconds += (deltaSec * val.playbackSpeed).round();
          _lastWatchTickAt = now;
        } else if (deltaSec > 5.0) {
          _lastWatchTickAt = now;
        }
      } else {
        _lastWatchTickAt = now;
      }
    } else {
      _lastWatchTickAt = null;
    }

    final prevIntro = _activeStreamData?.introSkip?.contains(_position.inSeconds) ?? false;
    final prevEnding = _activeStreamData?.endingSkip?.contains(_position.inSeconds) ?? false;
    final nextDuration = val.duration > Duration.zero ? val.duration : _duration;
    final nextIntro = _activeStreamData?.introSkip?.contains(val.position.inSeconds) ?? false;
    final nextEnding = _activeStreamData?.endingSkip?.contains(val.position.inSeconds) ?? false;

    final stateChanged = val.isPlaying != _isPlaying ||
        val.isBuffering != _isBuffering ||
        nextDuration != _duration ||
        nextIntro != prevIntro ||
        nextEnding != prevEnding;

    _position = val.position;
    _duration = nextDuration;
    _buffered = maxBuf;
    _playbackClockTick.value = _playbackClockTick.value + 1;

    if (stateChanged) {
      _mutate(() {
        _isPlaying = val.isPlaying;
        _isBuffering = val.isBuffering;
      });
    }

    _maybeStartAutoNextCountdown();
    _persistProgressToFirestore();
  }

  Future<bool> _bindStreamData(
    EpisodeStreamData data, {
    bool forceReload = false,
    bool seamlessHotSwap = false,
  }) async {
    // Normalize quality & server before checking `_loadedStreamKey` to avoid a
    // duplicate dispose/re-initialize cycle on initial load.
    final preferredHeight =
        ref.read(appSettingsProvider).defaultQuality.targetHeight;
    var nextQuality = _selectedQuality;
    if (data.qualities.isNotEmpty &&
        (nextQuality.isEmpty ||
            !data.qualities.any((q) => q.label == nextQuality))) {
      nextQuality = EpisodeStreamData.pickPreferredQualityLabel(
        data.qualities,
        preferredHeight: preferredHeight,
      );
    }
    final orderedMirrors = _orderedMirrorsForQuality(data, nextQuality);
    var nextServerId = _selectedServerId;
    if (orderedMirrors.isNotEmpty &&
        (nextServerId.isEmpty ||
            !orderedMirrors.any(
              (s) => s.id == nextServerId && s.quality == nextQuality,
            ))) {
      nextServerId = orderedMirrors.first.id;
    } else if (data.servers.isNotEmpty &&
        (nextServerId.isEmpty ||
            !data.servers.any((s) => s.id == nextServerId))) {
      nextServerId = data.servers.first.id;
    }

    final key = '${data.episodeId}|$nextServerId|$nextQuality';
    if (!forceReload && _loadedStreamKey == key) return true;
    _loadedStreamKey = key;
    _activeStreamData = data;
    _selectedQuality = nextQuality;
    _selectedServerId = nextServerId;

    if (data.durationSeconds > 60 && _videoController == null) {
      _duration = Duration(seconds: data.durationSeconds);
    }

    _mutate(() {});

    // Keep adopted Floating PiP controller active without tearing it down.
    if (!forceReload &&
        _hasAdoptedController &&
        _videoController != null &&
        _videoController!.value.isInitialized) {
      _hasAdoptedController = false;
      _scheduleControlsAutoHide();
      return true;
    }

    final localPath = widget.args.localFilePath?.trim();
    if (localPath != null &&
        localPath.toLowerCase().endsWith('.mp4') &&
        !kIsWeb) {
      final localFile = File(localPath);
      if (await localFile.exists()) {
        return _initializeNativeVideo(
          file: localFile,
          seekTo: _position,
          keepCurrentPlaying: seamlessHotSwap,
        );
      }
    }

    if (data.isDemoFallback) {
      _mutate(() {
        _streamErrorMessage = null;
        _isBuffering = false;
        _usingWebEmbed = false;
      });
      return true;
    }

    final qualityObj = data.qualities
        .where((q) => q.label == _selectedQuality)
        .cast<StreamQualityOption?>()
        .firstOrNull;
    final serverObj = data.servers
            .where((s) => s.id == _selectedServerId)
            .cast<StreamServerOption?>()
            .firstOrNull ??
        (data.servers.isNotEmpty ? data.servers.first : null);

    final preferServer = serverObj != null &&
        serverObj.url.trim().isNotEmpty &&
        (qualityObj == null || serverObj.quality == _selectedQuality);

    final targetUrl = preferServer
        ? serverObj.url.trim()
        : (qualityObj?.url?.trim().isNotEmpty == true)
            ? qualityObj!.url!.trim()
            : (serverObj?.url.trim() ?? '');
    final isDirect = preferServer
        ? serverObj.isDirectVideo
        : (qualityObj?.url?.trim().isNotEmpty == true)
            ? qualityObj!.isDirectVideo
            : (serverObj?.isDirectVideo ?? false);
    final headers = preferServer
        ? serverObj.headers
        : (qualityObj?.url?.trim().isNotEmpty == true)
            ? qualityObj!.headers
            : (serverObj?.headers ?? const <String, String>{});

    if (kDebugMode) {
      debugPrint(
        '[Leviathan] Player bind: ep=${data.episodeId} srv=$_selectedServerId q=$_selectedQuality direct=$isDirect hotSwap=$seamlessHotSwap url=$targetUrl',
      );
    }

    if (targetUrl.isEmpty) {
      if (!seamlessHotSwap) {
        _mutate(() {
          _isBuffering = false;
          _isPlaying = false;
          _streamErrorMessage =
              'Sumber stream belum tersedia. Ketuk Muat Ulang atau pilih kualitas lain.';
        });
      }
      return false;
    }

    final security = await NetworkSecurityService.ensureSafe();
    if (security.isBlocked) {
      _mutate(() {
        _isBuffering = false;
        _isPlaying = false;
        _streamErrorMessage = security.message;
      });
      return false;
    }

    final sameQualityBackups = _orderedMirrorsForQuality(
      data,
      _selectedQuality,
      includeOtherQualitiesAsLastResort: !seamlessHotSwap && _selectedQuality != '1080p',
    ).where((s) => s.id != _selectedServerId).toList(growable: false);

    if (isDirect) {
      return _initializeNativeVideo(
        networkUrl: targetUrl,
        headers: headers,
        seekTo: _position,
        keepCurrentPlaying: seamlessHotSwap,
        fallbackServers: sameQualityBackups,
      );
    } else {
      _initializeEmbedWebView(targetUrl, headers: headers);
      return true;
    }
  }

  Future<bool> _fallbackToAlternateMirror(
    List<StreamServerOption> fallbackServers, {
    required Duration seekTo,
    required bool keepCurrentPlaying,
  }) async {
    final nextMirror = fallbackServers.first;
    _failedMirrorIds.add(_selectedServerId);
    _selectedServerId = nextMirror.id;
    _selectedQuality = nextMirror.quality;
    _loadedStreamKey =
        '${_activeStreamData?.episodeId ?? _currentEpisodeId}|${nextMirror.id}|${nextMirror.quality}';
    if (nextMirror.isDirectVideo) {
      return _initializeNativeVideo(
        networkUrl: nextMirror.url,
        headers: nextMirror.headers,
        seekTo: seekTo,
        keepCurrentPlaying: keepCurrentPlaying,
        fallbackServers: fallbackServers.skip(1).toList(growable: false),
      );
    }
    _initializeEmbedWebView(nextMirror.url, headers: nextMirror.headers);
    return true;
  }

  Future<bool> _initializeNativeVideo({
    String? networkUrl,
    File? file,
    Map<String, String> headers = const <String, String>{},
    Duration seekTo = Duration.zero,
    bool keepCurrentPlaying = false,
    List<StreamServerOption> fallbackServers = const <StreamServerOption>[],
  }) async {
    final swapToken = ++_pendingSwapToken;
    final pauseGeneration = _pauseGeneration;
    bool isCurrent() =>
        mounted && !_handedOffToPip && swapToken == _pendingSwapToken;
    final canHotSwap = keepCurrentPlaying &&
        _videoController != null &&
        _videoController!.value.isInitialized;

    if (!canHotSwap) {
      _disposeVideoController();
      _mutate(() {
        _usingWebEmbed = false;
        _streamErrorMessage = null;
        _isBuffering = true;
      });
    }

    VideoPlayerController? nextController;
    try {
      final androidViewType = DeviceControlsService.isAndroid
          ? VideoViewType.platformView
          : VideoViewType.textureView;
      if (file == null) {
        if (NetworkSecurityService.liveStatus.value.isBlocked) {
          throw const NetworkSecurityBlockedException(NetworkSecurityStatus());
        }
        final parsedUri = Uri.tryParse((networkUrl ?? '').trim());
        if (!StreamUrlSecurity.isSafeExternalMediaUri(parsedUri) ||
            StreamUrlSecurity.isDisallowedPayloadUri(parsedUri!)) {
          throw StateError('Tautan stream tidak valid atau tidak aman');
        }
        nextController = VideoPlayerController.networkUrl(
          parsedUri,
          httpHeaders: headers,
          viewType: androidViewType,
        );
      } else {
        nextController = VideoPlayerController.file(
          file,
          viewType: androidViewType,
        );
      }

      await nextController.initialize().timeout(const Duration(seconds: 12));
      if (!isCurrent()) {
        try {
          await nextController.dispose();
        } catch (_) {}
        return false;
      }

      // Read live playback position right at the swap moment so resolution switches stay continuous.
      final oldController = canHotSwap ? _videoController : null;
      bool playbackRequested() {
        if (!isCurrent() || _isRouteCovered || !_isPlaying ||
            pauseGeneration != _pauseGeneration) {
          return false;
        }
        final old = oldController?.value;
        return old == null ||
            (old.isPlaying && !old.isCompleted &&
                (old.duration == Duration.zero || old.position < old.duration));
      }
      final liveSeekTarget =
          oldController != null ? oldController.value.position : seekTo;

      final maxSafeSeek = nextController.value.duration > const Duration(seconds: 5)
          ? nextController.value.duration - const Duration(seconds: 2)
          : nextController.value.duration;
      if (liveSeekTarget > Duration.zero && maxSafeSeek > Duration.zero) {
        await nextController.seekTo(liveSeekTarget > maxSafeSeek ? maxSafeSeek : liveSeekTarget);
      }
      await nextController.setPlaybackSpeed(_playbackSpeed);
      await nextController.setVolume(
        DeviceControlsService.isAndroid
            ? (_volume > 0.01 ? 1.0 : 0.0)
            : _volume,
      );
      if (playbackRequested()) {
        await nextController.play();
        if (!playbackRequested()) await nextController.pause();
      }

      if (!isCurrent()) {
        try {
          await nextController.dispose();
        } catch (_) {}
        return false;
      }

      if (oldController != null) {
        oldController.removeListener(_onVideoControllerTick);
      }
      nextController.addListener(_onVideoControllerTick);
      _videoController = nextController;
      _videoSurfaceVersion += 1;

      if (mounted) {
        _mutate(() {
          _usingWebEmbed = false;
          _streamErrorMessage = null;
          _isBuffering = false;
          _isPlaying = nextController!.value.isPlaying;
          if (nextController.value.duration > Duration.zero) {
            _duration = nextController.value.duration;
          }
          _position = nextController.value.position;
        });
        _scheduleControlsAutoHide();
        _syncNativePipState(_resolvedDetail());
      }

      if (oldController != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(oldController.dispose());
        });
      }
      _prefetchAdjacentEpisodeStream();
      return true;
    } catch (err) {
      if (kDebugMode) {
        debugPrint('[Leviathan] Native video init failed (hotSwap=$canHotSwap): $err');
      }
      if (nextController != null && !identical(nextController, _videoController)) {
        try {
          await nextController.dispose();
        } catch (_) {}
      }
      if (!mounted || _handedOffToPip || swapToken != _pendingSwapToken) return false;
      if (canHotSwap) {
        if (mounted && fallbackServers.isNotEmpty) {
          return _fallbackToAlternateMirror(
            fallbackServers,
            seekTo: _videoController?.value.position ?? seekTo,
            keepCurrentPlaying: true,
          );
        }
        return false;
      }

      final lower = file == null ? _decoderFallback(err) : null;
      if (lower != null) {
        showLeviathanToast(context, message: 'Decoder 1080p bermasalah · Beralih ke 720p');
        return _fallbackToAlternateMirror([lower], seekTo: seekTo, keepCurrentPlaying: false);
      }
      if (fallbackServers.isNotEmpty) {
        return _fallbackToAlternateMirror(
          fallbackServers,
          seekTo: seekTo,
          keepCurrentPlaying: false,
        );
      }
      final diagnosis = file == null
          ? await diagnoseStream(networkUrl ?? '', headers)
          : '';
      if (mounted && !_handedOffToPip && swapToken == _pendingSwapToken) {
        final offline = ref.read(isOfflineProvider);
        _mutate(() {
          _isBuffering = false;
          _isPlaying = false;
          _streamErrorMessage = offline
              ? 'Anda tidak terhubung ke internet. Periksa Wi-Fi atau data seluler lalu ketuk Muat Ulang.'
              : 'Stream gagal dimuat. Ketuk Muat Ulang atau coba kualitas lain untuk lanjut di ${formatPlayerClock(_position)}.\n$diagnosis';
        });
      }
      return false;
    }
  }

  void _initializeEmbedWebView(
    String url, {
    Map<String, String> headers = const <String, String>{},
  }) {
    _pendingSwapToken++;
    _disposeVideoController();
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _session.setSleep(SleepTimerMode.off);
    if (kIsWeb) return;
    if (NetworkSecurityService.liveStatus.value.isBlocked) {
      _mutate(() {
        _usingWebEmbed = false;
        _isBuffering = false;
        _isPlaying = false;
        _streamErrorMessage = NetworkSecurityService.liveStatus.value.message;
      });
      return;
    }
    final initialUri = Uri.tryParse(url.trim());
    if (!StreamUrlSecurity.isSafeExternalMediaUri(initialUri) ||
        StreamUrlSecurity.isDisallowedPayloadUri(initialUri!)) {
      _mutate(() {
        _usingWebEmbed = false;
        _isBuffering = false;
        _streamErrorMessage =
            'Tautan embed tidak valid atau tidak aman. Pilih kualitas lain atau muat ulang.';
      });
      return;
    }
    final trustedEmbedHosts = <String>{
      initialUri.host,
      for (final srv in (_activeStreamData?.servers ?? const <StreamServerOption>[]))
        if (!srv.isDirectVideo)
          if (Uri.tryParse(srv.url.trim()) case final u?
              when StreamUrlSecurity.isSafeExternalMediaUri(u))
            u.host,
    };
    try {
      final web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.black)
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              if (NetworkSecurityService.liveStatus.value.isBlocked) {
                return NavigationDecision.prevent;
              }
              if (request.isMainFrame) {
                unawaited(NetworkSecurityService.ensureSafe(force: true));
              }
              final raw = request.url.trim();
              if (raw == 'about:blank') return NavigationDecision.navigate;
              final nextUri = Uri.tryParse(raw);
              if (!StreamUrlSecurity.isSafeExternalMediaUri(nextUri) ||
                  StreamUrlSecurity.isDisallowedPayloadUri(nextUri!)) {
                return NavigationDecision.prevent;
              }
              if (request.isMainFrame) {
                if (!StreamUrlSecurity.isSameOriginOrSubdomain(
                  nextUri.host,
                  initialUri.host,
                )) {
                  return NavigationDecision.prevent;
                }
              } else {
                final allowedSubframe = trustedEmbedHosts.any(
                  (trustedHost) => StreamUrlSecurity.isSameOriginOrSubdomain(
                    nextUri.host,
                    trustedHost,
                  ),
                );
                if (!allowedSubframe) {
                  return NavigationDecision.prevent;
                }
              }
              return NavigationDecision.navigate;
            },
            onWebResourceError: (err) {
              if (!mounted || err.isForMainFrame == false) return;
              _mutate(() {
                _isBuffering = false;
                _streamErrorMessage =
                    'Koneksi stream terputus (${err.errorCode}). Ketuk Muat Ulang untuk lanjut di ${formatPlayerClock(_position)}.';
              });
            },
            onPageFinished: (_) {
              _mutate(() => _isBuffering = false);
            },
          ),
        )
        ..loadRequest(initialUri, headers: headers);
      if (mounted) {
        _controlsHideTimer?.cancel();
        _mutate(() {
          _webViewController = web;
          _usingWebEmbed = true;
          _controlsVisible = true;
          _streamErrorMessage = null;
          _isBuffering = false;
        });
      }
    } catch (_) {
      _mutate(() {
        _usingWebEmbed = false;
        _isBuffering = false;
        _streamErrorMessage =
            'Sumber video tidak dapat dibuka. Ketuk Muat Ulang atau pilih kualitas lain.';
      });
    }
  }

  StreamServerOption _currentServer() {
    final list = _activeStreamData?.servers ?? const <StreamServerOption>[];
    for (final s in list) {
      if (s.id == _selectedServerId) return s;
    }
    if (list.isNotEmpty) return list.first;
    return const StreamServerOption(
      id: 'srv_1',
      name: 'Server 1 · CDN Jakarta',
      shortLabel: 'CDN 1',
      subtitle: '18 ms · Aktif · Auto-Switch',
      url: '',
    );
  }

  Future<void> _switchQuality(StreamQualityOption option) async {
    if (option.label == _selectedQuality && _streamErrorMessage == null) return;
    final fromQ = _selectedQuality;
    final prevServerId = _selectedServerId;
    final prevLoadedKey = _loadedStreamKey;
    final prevOffline = _playingOfflineFile;
    HapticFeedback.selectionClick();
    _failedMirrorIds.clear();
    _bufferStallTimer?.cancel();
    _bufferStallTimer = null;

    // If the user taps the quality already saved offline, play directly from
    // local storage at the current timestamp with zero internet data.
    final offlineDl = _currentOfflineDownloadItem();
    final offlineQuality = offlineDl != null
        ? (EpisodeStreamData.normalizeQualityLabel(offlineDl.qualityLabel) ??
            offlineDl.qualityLabel)
        : null;
    if (offlineDl != null &&
        offlineQuality != null &&
        offlineQuality.toLowerCase() == option.label.toLowerCase()) {
      final path = offlineDl.localFilePath?.trim();
      if (path != null && path.isNotEmpty) {
        final file = File(path);
        if (await file.exists()) {
          final resumePos = _position;
          _mutate(() {
            _hasManualQualitySelection = true;
            _playingOfflineFile = true;
            _isSwitchingResolution = false;
            _selectedQuality = option.label;
            _streamErrorMessage = null;
            _resolutionToastMessage = 'Memutar offline · ${option.label}';
          });
          await _initializeNativeVideo(file: file, seekTo: resumePos);
          return;
        }
      }
    }

    _mutate(() {
      _hasManualQualitySelection = true;
      _playingOfflineFile = false;
      _isSwitchingResolution = true;
      _switchFromQuality = fromQ;
      _switchTargetQuality = option;
      _selectedQuality = option.label;
      _selectedServerId = '';
      _streamErrorMessage = null;
      _resolutionToastMessage = null;
    });

    final data = _activeStreamData;
    var switchedOk = true;
    if (data != null && !data.isDemoFallback) {
      switchedOk = await _bindStreamData(
        data,
        forceReload: true,
        seamlessHotSwap: true,
      );
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 520));
    }
    if (!mounted) return;

    if (!switchedOk) {
      _mutate(() {
        _isSwitchingResolution = false;
        _playingOfflineFile = prevOffline;
        _selectedQuality = fromQ;
        _selectedServerId = prevServerId;
        _loadedStreamKey = prevLoadedKey;
      });
      showLeviathanToast(
        context,
        message: 'Gagal beralih ke ${option.label}',
        subtitle: 'Pemutaran tetap dilanjutkan di $fromQ.',
        icon: LucideIcons.circle_alert,
        tone: LeviathanToastTone.warning,
      );
      return;
    }

    _mutate(() {
      _isSwitchingResolution = false;
      _resolutionToastMessage =
          'Kualitas diubah ke ${option.displayWithBadge} · ${option.estimatedSizeLabel}';
    });

    _resolutionToastTimer?.cancel();
    _resolutionToastTimer = Timer(const Duration(milliseconds: 2600), () {
      _mutate(() => _resolutionToastMessage = null);
    });
  }

  /// Warms the next episode's stream URL while the current one plays, so
  /// auto-next / manual "next" hits the cache instead of a cold scrape.
  void _prefetchAdjacentEpisodeStream() {
    final detail = _resolvedDetail();
    final nextEp = _findAdjacentEpisode(detail, delta: 1);
    if (nextEp == null) return;
    final nextId = nextEp.episodeId.trim();
    if (nextId.isEmpty || nextId == _currentEpisodeId) return;
    if (!_prefetchedStreamIds.add(nextId)) return;
    if (EpisodeStreamCacheStore.readFresh(nextId) != null) return;

    final repo = ref.read(leviathanRepositoryProvider);
    unawaited(
      repo
          .fetchEpisodeStream(
            nextId,
            fallbackTitle: detail.title,
            fallbackEpisodeNumber: nextEp.episodeNumber,
          )
          .then(EpisodeStreamCacheStore.write)
          .catchError((Object _) {
        _prefetchedStreamIds.remove(nextId);
      }),
    );
  }

  void _switchEpisode(AnimeEpisode ep) {
    if (ep.episodeNumber == _currentEpisodeNumber &&
        ep.episodeId == _currentEpisodeId) {
      return;
    }
    HapticFeedback.selectionClick();
    _endHoldFastSpeed();
    _persistProgressToFirestore(force: true);
    _autoNextTimer?.cancel();
    _autoNextTimer = null;
    _bufferStallTimer?.cancel();
    _bufferStallTimer = null;
    _failedMirrorIds.clear();
    _pendingSwapToken++;
    _disposeVideoController();
    _disposeWebViewController();

    _mutate(() {
      _currentEpisodeNumber = ep.episodeNumber > 0 ? ep.episodeNumber : 1;
      _currentEpisodeId = ep.episodeId.trim().isNotEmpty
          ? ep.episodeId.trim()
          : '${widget.args.animeId}-ep-${ep.episodeNumber}';
      _position = Duration.zero;
      _isPlaying = true;
      _streamErrorMessage = null;
      _loadedStreamKey = null;
      _autoNextDismissed = false;
      _session.completedBy = null;
      _session.tried720p = false;
      _lastSyncedSecond = -999;
      _pendingWatchedSeconds = 0;
      _realWatchedSeconds = 0;
      _titleTriedAt = null;
      _lastWatchTickAt = null;
      _showLandscapeDrawer = false;
    });
    _scheduleControlsAutoHide();
  }

  AnimeEpisode? _findAdjacentEpisode(AnimeDetail detail, {required int delta}) {
    final targetNum = _currentEpisodeNumber + delta;
    for (final ep in detail.episodes) {
      if (ep.episodeNumber == targetNum) return ep;
    }
    return null;
  }

  void _maybeStartAutoNextCountdown() {
    final remaining = _duration.inSeconds - _position.inSeconds;
    if (_sleepTimerMode == SleepTimerMode.endOfEpisode) {
      if (_duration > Duration.zero && _position >= _duration) {
        _session.expireSleep();
      }
      return;
    }
    if (_isRouteCovered || !ref.read(appSettingsProvider).autoNextEpisode) return;
    if (_autoNextDismissed || _autoNextTimer != null) return;
    final detail = _resolvedDetail();
    final nextEp = _findAdjacentEpisode(detail, delta: 1);
    if (nextEp == null) return;
    if (_duration.inSeconds > 30 && remaining <= 10 && remaining >= 0) {
      _mutate(() => _autoNextCountdown = 5);
      _autoNextTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_isRouteCovered || _handedOffToPip || _autoNextDismissed ||
            _sleepTimerMode == SleepTimerMode.endOfEpisode ||
            !ref.read(appSettingsProvider).autoNextEpisode) {
          timer.cancel();
          _autoNextTimer = null;
          return;
        }
        if (_autoNextCountdown <= 1) {
          timer.cancel();
          _autoNextTimer = null;
          _switchEpisode(nextEp);
        } else {
          _mutate(() => _autoNextCountdown -= 1);
        }
      });
    }
  }
}
