import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pica_comic/pages/video_site/video_history.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:video_player/video_player.dart';

/// 原生视频播放页：直接播放 m3u8（HLS），无网页、无广告。
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.parts,
    required this.initialIndex,
    required this.title,
    this.item,
  });

  final List<VideoPart> parts;

  final int initialIndex;

  final String title;

  /// 所属视频（用于记录观看历史）
  final VideoItem? item;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage>
    with WidgetsBindingObserver {
  static double _lastSpeed = 1.0;

  VideoPlayerController? _controller;
  int _index = 0;
  double _speed = 1.0;
  bool _initializing = true;
  String? _error;
  bool _fullscreen = false;
  bool _controlsVisible = true;
  Timer? _hideTimer;

  // 续播进度保存
  Timer? _progressTimer;
  int? _lastSavedPos;
  int? _lastSavedPart;

  // 左右滑动屏幕调节进度
  bool _seeking = false;
  Duration _seekBase = Duration.zero;
  Duration _seekTarget = Duration.zero;
  DateTime? _lastPreviewSeekAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _index = widget.initialIndex.clamp(0, widget.parts.length - 1).toInt();
    _speed = _lastSpeed;
    _initController();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    // 退出前保存当前播放进度，下次进入续播
    _saveProgress(force: true);
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onControllerChanged);
      unawaited(controller.dispose());
    }
    _restoreSystemUi();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _saveProgress(force: true);
    }
  }

  /// 定时保存播放进度（每 5 秒，进度变化时写入历史记录）
  void _startProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _saveProgress();
    });
  }

  /// 保存当前分段播放位置；已播完则清零（下次从头播放）
  void _saveProgress({bool force = false}) {
    final controller = _controller;
    final item = widget.item;
    if (controller == null || item == null) {
      return;
    }
    if (!controller.value.isInitialized) {
      return;
    }
    if (_index < 0 || _index >= widget.parts.length) {
      return;
    }
    final value = controller.value;
    final durationMs = value.duration.inMilliseconds;
    var posMs = value.position.inMilliseconds;
    if (posMs < 0) {
      posMs = 0;
    }
    if (durationMs > 0 && posMs >= durationMs - 1500) {
      posMs = 0;
    }
    if (!force && _lastSavedPart == _index && _lastSavedPos == posMs) {
      return;
    }
    _lastSavedPart = _index;
    _lastSavedPos = posMs;
    unawaited(VideoHistory.record(
      item,
      partIndex: _index,
      partTitle: widget.parts[_index].title,
      positionMs: posMs,
    ));
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (controller == null || !mounted) {
      return;
    }
    if (controller.value.hasError && _error == null) {
      setState(() {
        _error = '播放失败，请重试或切换其它分段'.tl;
        _initializing = false;
      });
    }
  }

  Future<void> _initController() async {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    final old = _controller;
    _controller = null;
    if (old != null) {
      old.removeListener(_onControllerChanged);
      try {
        await old.dispose();
      } catch (_) {
        // 忽略释放异常
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _initializing = true;
      _error = null;
      _controlsVisible = true;
    });
    final part = widget.parts[_index];
    final controller = VideoPlayerController.networkUrl(Uri.parse(part.url));
    _controller = controller;
    controller.addListener(_onControllerChanged);
    try {
      await controller.initialize();
      if (!mounted || _controller != controller) {
        return;
      }
      if (controller.value.hasError) {
        setState(() {
          _initializing = false;
          _error = '播放失败，请重试或切换其它分段'.tl;
        });
        return;
      }
      // 续播：上次看到的是同一分段时，跳转到上次的播放位置
      var startPosMs = 0;
      final item = widget.item;
      if (item != null) {
        await VideoHistory.ensureLoaded();
        final saved = VideoHistory.find(item);
        final durationMs = controller.value.duration.inMilliseconds;
        if (saved != null &&
            saved.partIndex == _index &&
            saved.positionMs > 0 &&
            (durationMs <= 0 || saved.positionMs < durationMs - 1500)) {
          startPosMs = saved.positionMs;
          await controller.seekTo(Duration(milliseconds: startPosMs));
          if (!mounted || _controller != controller) {
            return;
          }
        }
      }
      await controller.setPlaybackSpeed(_speed);
      await controller.play();
      if (!mounted || _controller != controller) {
        return;
      }
      setState(() => _initializing = false);
      _showControls();
      if (item != null) {
        _lastSavedPart = _index;
        _lastSavedPos = startPosMs;
        unawaited(VideoHistory.record(
          item,
          partIndex: _index,
          partTitle: part.title,
          positionMs: startPosMs,
        ));
      }
      _startProgressTimer();
    } catch (_) {
      if (!mounted || _controller != controller) {
        return;
      }
      setState(() {
        _initializing = false;
        _error = '播放失败，请重试或切换其它分段'.tl;
      });
    }
  }

  void _showControls({bool autoHide = true}) {
    _hideTimer?.cancel();
    if (mounted && !_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    if (autoHide) {
      _hideTimer = Timer(const Duration(seconds: 4), () {
        if (!mounted) {
          return;
        }
        final playing = _controller?.value.isPlaying ?? false;
        if (playing) {
          setState(() => _controlsVisible = false);
        }
      });
    }
  }

  void _onTapVideo() {
    if (_controlsVisible) {
      _hideTimer?.cancel();
      setState(() => _controlsVisible = false);
    } else {
      _showControls();
    }
  }

  /// 左右滑动屏幕调节时间轴：滑动距离按屏幕宽度映射到视频总时长
  void _onSeekDragStart(DragStartDetails details) {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    final value = controller.value;
    if (value.duration <= Duration.zero) {
      return;
    }
    _hideTimer?.cancel();
    setState(() {
      _seeking = true;
      _seekBase = value.position;
      _seekTarget = value.position;
    });
  }

  void _onSeekDragUpdate(DragUpdateDetails details) {
    if (!_seeking) {
      return;
    }
    final controller = _controller;
    if (controller == null) {
      return;
    }
    final durationMs = controller.value.duration.inMilliseconds;
    if (durationMs <= 0) {
      return;
    }
    final screenWidth = MediaQuery.of(context).size.width;
    if (screenWidth <= 0) {
      return;
    }
    final deltaMs = details.delta.dx / screenWidth * durationMs;
    final nextMs =
        (_seekTarget.inMilliseconds + deltaMs).clamp(0, durationMs).round();
    setState(() {
      _seekTarget = Duration(milliseconds: nextMs);
    });
    // 拖动过程中节流预览跳转，松手时再精确跳转
    final now = DateTime.now();
    final last = _lastPreviewSeekAt;
    if (last == null || now.difference(last).inMilliseconds >= 180) {
      _lastPreviewSeekAt = now;
      unawaited(controller.seekTo(_seekTarget));
    }
  }

  void _finishSeek() {
    if (!_seeking) {
      return;
    }
    final controller = _controller;
    final target = _seekTarget;
    setState(() => _seeking = false);
    _lastPreviewSeekAt = null;
    if (controller != null) {
      unawaited(controller.seekTo(target));
    }
    _showControls();
  }

  String _fmtDelta(Duration d) {
    final negative = d.isNegative;
    final abs = d.abs();
    final h = abs.inHours;
    final m = abs.inMinutes.remainder(60);
    final s = abs.inSeconds.remainder(60);
    String two(int v) => v.toString().padLeft(2, '0');
    final text = h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
    return '${negative ? '-' : '+'}$text';
  }

  Future<void> _toggleFullscreen() async {
    final next = !_fullscreen;
    setState(() => _fullscreen = next);
    if (next) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
    _showControls();
  }

  void _restoreSystemUi() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  void _switchPart(int index) {
    if (index < 0 || index >= widget.parts.length || index == _index) {
      return;
    }
    _progressTimer?.cancel();
    _saveProgress(force: true);
    _lastSavedPart = null;
    _lastSavedPos = null;
    setState(() => _index = index);
    _initController();
  }

  String _speedText(double v) {
    if (v == v.roundToDouble()) {
      return '${v.toStringAsFixed(1)}x';
    }
    return '${v}x';
  }

  void _applySpeed(double v) {
    setState(() => _speed = v);
    _lastSpeed = v;
    final controller = _controller;
    if (controller != null) {
      unawaited(controller.setPlaybackSpeed(v));
    }
    _showControls();
  }

  Future<void> _showSpeedSheet() async {
    _hideTimer?.cancel();
    const options = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    final selected = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '播放速度'.tl,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (final v in options)
                ListTile(
                  dense: true,
                  title: Text(
                    _speedText(v),
                    style: TextStyle(
                      color: v == _speed ? Colors.amber : Colors.white,
                      fontWeight:
                          v == _speed ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                  trailing: v == _speed
                      ? const Icon(Icons.check_rounded, color: Colors.amber)
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(v),
                ),
            ],
          ),
        );
      },
    );
    if (!mounted) {
      return;
    }
    if (selected != null) {
      _applySpeed(selected);
    } else {
      _showControls();
    }
  }

  String _fmt(Duration d) {
    if (d.isNegative) {
      d = Duration.zero;
    }
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: !_fullscreen,
        bottom: !_fullscreen,
        left: !_fullscreen,
        right: !_fullscreen,
        child: Column(
          children: [
            Expanded(child: _buildVideoArea(context)),
            if (widget.parts.length > 1 && !_fullscreen)
              _buildPartsBar(context),
          ],
        ),
      ),
    );
  }

  Widget _buildVideoArea(BuildContext context) {
    final controller = _controller;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  color: Colors.white70, size: 44),
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _initController,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text('重试'.tl),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    label: Text('返回'.tl),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (_initializing || controller == null) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    return Stack(
      children: [
        Positioned.fill(
          child: Center(
            child: ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, child) {
                final ratio =
                    value.aspectRatio > 0 ? value.aspectRatio : 16 / 9;
                return AspectRatio(
                  aspectRatio: ratio,
                  child: VideoPlayer(controller),
                );
              },
            ),
          ),
        ),
        Positioned.fill(child: _buildControls(context, controller)),
        if (_seeking) _buildSeekHud(context, controller),
      ],
    );
  }

  /// 滑动调节进度时的预览提示（时间 / 总时长 / 快进快退量）
  Widget _buildSeekHud(
      BuildContext context, VideoPlayerController controller) {
    final duration = controller.value.duration;
    final delta = _seekTarget - _seekBase;
    return IgnorePointer(
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xCC000000),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    delta.isNegative
                        ? Icons.fast_rewind_rounded
                        : Icons.fast_forward_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${_fmt(_seekTarget)} / ${_fmt(duration)}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                _fmtDelta(delta),
                style: const TextStyle(
                  color: Colors.amber,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildControls(
      BuildContext context, VideoPlayerController controller) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final duration = value.duration;
        final position = value.position;
        final maxMs = duration.inMilliseconds > 0
            ? duration.inMilliseconds.toDouble()
            : 1.0;
        final posMs =
            position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
        final partLabel = widget.parts.length > 1
            ? '${widget.title} · 第 ${_index + 1} 段'
            : widget.title;
        final playing = value.isPlaying;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onTapVideo,
          onHorizontalDragStart: _onSeekDragStart,
          onHorizontalDragUpdate: _onSeekDragUpdate,
          onHorizontalDragEnd: (_) => _finishSeek(),
          onHorizontalDragCancel: _finishSeek,
          child: AnimatedOpacity(
            opacity: _controlsVisible ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x99000000), Color(0x00000000)],
                        ),
                      ),
                      padding: const EdgeInsets.only(
                          left: 2, right: 8, top: 2, bottom: 14),
                      child: Row(
                        children: [
                          IconButton(
                            icon: const Icon(Icons.arrow_back,
                                color: Colors.white),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Expanded(
                            child: Text(
                              partLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 15),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Center(
                    child: value.isBuffering
                        ? const SizedBox(
                            width: 46,
                            height: 46,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 3),
                          )
                        : IconButton(
                            iconSize: 68,
                            color: Colors.white,
                            icon: Icon(playing
                                ? Icons.pause_circle_filled
                                : Icons.play_circle_filled),
                            onPressed: () {
                              if (playing) {
                                controller.pause();
                                _showControls(autoHide: false);
                              } else {
                                if (duration > Duration.zero &&
                                    position >= duration) {
                                  controller.seekTo(Duration.zero);
                                }
                                controller.play();
                                _showControls();
                              }
                            },
                          ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0x99000000), Color(0x00000000)],
                        ),
                      ),
                      padding: const EdgeInsets.only(
                          left: 12, right: 2, bottom: 2, top: 12),
                      child: Row(
                        children: [
                          Text(_fmt(position),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 12)),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 2.5,
                                thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 6),
                                overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 12),
                                activeTrackColor: Colors.white,
                                inactiveTrackColor: Colors.white30,
                                thumbColor: Colors.white,
                                overlayColor: Colors.white24,
                              ),
                              child: Slider(
                                value: posMs,
                                max: maxMs,
                                onChanged: (v) {
                                  controller
                                      .seekTo(Duration(milliseconds: v.round()));
                                  _showControls();
                                },
                                onChangeEnd: (_) => _showControls(),
                              ),
                            ),
                          ),
                          Text(_fmt(duration),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 12)),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _showSpeedSheet,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 8),
                              child: Text(
                                _speedText(_speed),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              _fullscreen
                                  ? Icons.fullscreen_exit_rounded
                                  : Icons.fullscreen_rounded,
                              color: Colors.white,
                            ),
                            onPressed: _toggleFullscreen,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPartsBar(BuildContext context) {
    final btnStyle = TextButton.styleFrom(
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white24,
    );
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          TextButton.icon(
            style: btnStyle,
            onPressed: _index > 0 ? () => _switchPart(_index - 1) : null,
            icon: const Icon(Icons.skip_previous_rounded, size: 20),
            label: Text('上一段'.tl),
          ),
          Expanded(
            child: Center(
              child: Text(
                '第 ${_index + 1} / ${widget.parts.length} 段',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          ),
          TextButton.icon(
            style: btnStyle,
            onPressed: _index < widget.parts.length - 1
                ? () => _switchPart(_index + 1)
                : null,
            icon: const Icon(Icons.skip_next_rounded, size: 20),
            label: Text('下一段'.tl),
          ),
        ],
      ),
    );
  }
}
