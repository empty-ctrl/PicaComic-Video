part of pica_settings;

/// 绅士漫画线路设置：
/// 线路列表改为来自官方发布页 https://wnacglink.com/（window.__INITIAL_CONFIG__ 的 sites），
/// 进入时自动并发测速，显示每条线路的速度（ms / 失败），可手动选择线路（写入 settings[31]）
/// 或一键自动选择最快线路。仅在原「点击更新API分流」处增强，不改动绅士漫画原有页面。
class HtSettings extends StatefulWidget {
  const HtSettings(this.popUp, {super.key});

  final bool popUp;

  @override
  State<HtSettings> createState() => _HtSettingsState();
}

class _HtSettingsState extends State<HtSettings> {
  @override
  void initState() {
    super.initState();
    // 进入设置页时后台拉取线路并测速（不阻塞页面）
    if (HtLineDiscovery.lastProbes.isEmpty) {
      _prepare(force: true);
    }
  }

  Future<void> _prepare({bool force = false}) async {
    try {
      final lines = await HtLineDiscovery.discover(force: force);
      if (mounted) {
        setState(() {});
      }
      await HtLineDiscovery.probeAll(lines);
      if (mounted) {
        setState(() {});
      }
    } catch (_) {
      // 忽略测速失败
    }
  }

  @override
  Widget build(BuildContext context) {
    final probes = HtLineDiscovery.lastProbes;
    HtLineProbe? currentProbe;
    for (final p in probes) {
      if (p.line.url == appdata.settings[31]) {
        currentProbe = p;
        break;
      }
    }
    return Column(
      children: [
        ListTile(title: Text("绅士漫画".tl)),
        ListTile(
          leading: const Icon(Icons.compare_arrows),
          title: Text("点击更新API分流".tl),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(appdata.settings[31].replaceFirst("https://", "")),
              if (currentProbe != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    currentProbe.ok
                        ? "当前线路速度：@m ms".tlParams({'m': '${currentProbe.ms}'})
                        : "当前线路测速：失败".tl,
                    style: TextStyle(
                      fontSize: 12,
                      color: currentProbe.ok ? Colors.green : Colors.red,
                    ),
                  ),
                )
              else if (probes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    "当前线路不在发布页列表中".tl,
                    style: const TextStyle(fontSize: 12, color: Colors.orange),
                  ),
                ),
            ],
          ),
          onTap: () => _chooseApiHost(context),
          trailing: const Icon(Icons.arrow_right),
        ),
      ],
    );
  }

  Future<void> _chooseApiHost(BuildContext context) async {
    var dialog = showLoadingDialog(context);
    List<HtLine> lines = [];
    try {
      lines = await HtLineDiscovery.discover(force: true)
          .timeout(const Duration(seconds: 12));
      if (lines.isEmpty) {
        lines = [...kHtFallbackLines];
      }
    } catch (_) {
      lines = [...kHtFallbackLines];
    }
    dialog.close();

    if (!context.mounted) return;

    String? choose = await showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        return _HtLineDialog(lines: lines, current: appdata.settings[31]);
      },
    );

    if (choose != null) {
      var u = choose.trim();
      if (!u.contains("https://") && !u.contains("http://")) {
        u = "https://$u";
      }
      if (!u.isURL) {
        showToast(message: "Invalid URL");
        return;
      }
      appdata.settings[31] = u.replaceFirst(RegExp(r'/+$'), '');
      appdata.updateSettings();
      setState(() {});
    }
  }
}

/// 线路选择弹窗：列出发布页所有线路 + 每条线路测速结果（ms / 失败），支持手动选择/自动选最快
class _HtLineDialog extends StatefulWidget {
  const _HtLineDialog({required this.lines, required this.current});

  final List<HtLine> lines;

  final String current;

  @override
  State<_HtLineDialog> createState() => _HtLineDialogState();
}

class _HtLineDialogState extends State<_HtLineDialog> {
  List<HtLineProbe> _probes = [];
  bool _probing = true;

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    setState(() {
      _probing = true;
    });
    // 当前线路不在发布页里时也一起测速，方便对比
    final list = <HtLine>[...widget.lines];
    final cur = widget.current.replaceFirst(RegExp(r'/+$'), '');
    if (cur.startsWith('http') && !list.any((e) => e.url == cur)) {
      list.add(HtLine(name: '当前线路'.tl, url: cur));
    }
    final ranked = await HtLineDiscovery.rank(list);
    if (!mounted) {
      return;
    }
    setState(() {
      _probes = ranked;
      _probing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final fastest = HtLineDiscovery.fastestOf(_probes);
    HtLineProbe? fastestProbe;
    if (fastest != null) {
      for (final p in _probes) {
        if (p.line.url == fastest.url) {
          fastestProbe = p;
          break;
        }
      }
    }
    final rows = _probes.isNotEmpty
        ? _probes
        : widget.lines.map((e) => HtLineProbe(e, null)).toList();
    return ContentDialog(
      title: "绅士漫画线路".tl,
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_probing)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Text("正在测速…".tl),
                    ],
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    fastest != null
                        ? "最快线路：@n（@m ms）".tlParams({
                            'n': fastest.name,
                            'm': '${fastestProbe?.ms ?? ''}',
                          })
                        : "所有线路测速失败，请检查网络".tl,
                    style: TextStyle(
                      fontSize: 12,
                      color: fastest != null ? Colors.green : Colors.red,
                    ),
                  ),
                ),
              for (final p in rows)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: _HtLineRow(
                    probe: p,
                    isCurrent: p.line.url ==
                        widget.current.replaceFirst(RegExp(r'/+$'), ''),
                    isFastest: fastest != null && p.line.url == fastest.url,
                  ),
                  onTap: () {
                    Navigator.of(context).pop(p.line.url);
                  },
                ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.bolt, color: Colors.orange),
                title: Text(
                  fastest != null
                      ? "自动选择最快线路：@n".tlParams({'n': fastest.name})
                      : "自动选择最快线路".tl,
                ),
                enabled: fastest != null,
                onTap: fastest == null
                    ? null
                    : () {
                        Navigator.of(context).pop(fastest.url);
                      },
              ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.refresh),
                title: Text("重新测速".tl),
                onTap: _probing ? null : _probe,
              ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.edit_outlined),
                title: Text("手动输入".tl),
                onTap: () async {
                  Navigator.of(context)
                      .pop(await _manualInputApiHost(context));
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop(null);
          },
          child: Text("取消".tl),
        ),
      ],
    );
  }

  Future<String?> _manualInputApiHost(BuildContext context) async {
    String? result;
    await showInputDialog(
      context: context,
      title: "手动输入API地址".tl,
      hintText: "www.example.com",
      initialValue: appdata.settings[31].replaceFirst("https://", ""),
      onConfirm: (value) {
        result = value;
        return null;
      },
    );
    return result;
  }
}

class _HtLineRow extends StatelessWidget {
  const _HtLineRow({
    required this.probe,
    required this.isCurrent,
    required this.isFastest,
  });

  final HtLineProbe probe;

  final bool isCurrent;

  final bool isFastest;

  @override
  Widget build(BuildContext context) {
    final line = probe.line;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      line.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight:
                            isCurrent ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (isCurrent)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: _HtTag("当前".tl, Colors.blue),
                    ),
                  if (isFastest)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: _HtTag("最快".tl, Colors.green),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                line.note.isNotEmpty
                    ? "${line.displayHost} · ${line.note}"
                    : line.displayHost,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _HtLinePing(probe: probe),
      ],
    );
  }
}

class _HtTag extends StatelessWidget {
  const _HtTag(this.text, this.color);

  final String text;

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style:
            TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _HtLinePing extends StatelessWidget {
  const _HtLinePing({required this.probe});

  final HtLineProbe probe;

  @override
  Widget build(BuildContext context) {
    final ms = probe.ms;
    if (ms == null) {
      return _PingStatus("失败".tl, Colors.red);
    }
    if (ms <= 300) {
      return _PingStatus("$ms" "ms", Colors.green);
    }
    if (ms <= 800) {
      return _PingStatus("$ms" "ms", Colors.orange);
    }
    return _PingStatus("$ms" "ms", Colors.deepOrange);
  }
}

class _PingStatus extends StatelessWidget {
  final String title;
  final Color color;

  const _PingStatus(this.title, this.color, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '\u2022',
          style: TextStyle(
            color: color,
          ),
        ),
        Text(" $title"),
      ],
    );
  }
}
