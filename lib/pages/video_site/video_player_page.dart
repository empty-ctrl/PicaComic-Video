import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  });

  final List<VideoPart> parts;

  final int initialIndex;

  final String title;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  VideoPlayerController? _controller;
  int _index = 0;
  bool _initializing = true;
  String? _error;
  bool _fullscreen = false;
  bool _controlsVisible = true;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.parts.length - 1).toInt();
    _initController();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onControllerChanged);
      unawaited(controller.dispose());
    }
    _restoreSystemUi();
    super.dispose();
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
      await controller.play();
      if (!mounted || _controller != controller) {
        return;
      }
      setState(() => _initializing = false);
      _showControls();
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
    setState(() => _index = index);
    _initController();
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
      ],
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
