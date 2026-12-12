import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/network/local_proxy_relay_service.dart';
import 'package:kazumi/services/network/proxy_manager.dart';
import 'package:kazumi/services/network/proxy_utils.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class ProxyEditorPage extends StatefulWidget {
  const ProxyEditorPage({super.key});

  @override
  State<ProxyEditorPage> createState() => _ProxyEditorPageState();
}

class _ProxyEditorPageState extends State<ProxyEditorPage> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController urlController = TextEditingController();
  final TextEditingController testUrlController = TextEditingController();

  bool _testing = false;
  String? _testStatusMessage;
  bool? _testSucceeded;

  @override
  void initState() {
    super.initState();
    urlController.text = GStorage.getSetting(SettingsKeys.proxyUrl);
    testUrlController.text = GStorage.getSetting(SettingsKeys.proxyTestUrl);
  }

  @override
  void dispose() {
    urlController.dispose();
    testUrlController.dispose();
    super.dispose();
  }

  String _effectiveTestUrl() {
    final raw = testUrlController.text.trim();
    if (raw.isEmpty) return 'https://www.google.com';
    return raw;
  }

  Future<void> _saveOnly({bool autoEnableIfFirst = true}) async {
    if (!_formKey.currentState!.validate()) return;
    final url = urlController.text.trim();
    final endpoint = ProxyUtils.parseProxyEndpoint(url);
    if (endpoint == null) {
      KazumiDialog.showToast(message: '代理地址格式无效');
      return;
    }

    final testUrl = testUrlController.text.trim();
    final wasConfigured = GStorage.getSetting(SettingsKeys.proxyConfigured);
    await GStorage.putSetting(SettingsKeys.proxyUrl, url);
    await GStorage.putSetting(SettingsKeys.proxyTestUrl, testUrl);
    await GStorage.putSetting(SettingsKeys.proxyConfigured, true);
    if (autoEnableIfFirst && !wasConfigured) {
      await GStorage.putSetting(SettingsKeys.proxyEnable, true);
    }
    await ProxyManager.applyProxyAsync();
    if (mounted) {
      KazumiDialog.showToast(message: '已保存 ${endpoint.protocol.label} 代理配置');
    }
  }

  Future<bool> _runConnectivityTest(ProxyEndpoint endpoint) async {
    final testUrl = _effectiveTestUrl();
    final sw = Stopwatch()..start();
    LocalProxyRelayService? tempRelay;
    Dio? dio;
    try {
      String connectHost = endpoint.host;
      int connectPort = endpoint.port;
      if (endpoint.requiresLocalRelay) {
        tempRelay = LocalProxyRelayService(
          connectTimeout: const Duration(seconds: 10),
          headerReadTimeout: const Duration(seconds: 10),
        );
        tempRelay.updateConfig(
          LocalProxyRelayConfig(
            upstream: endpoint,
            routingMode: ProxyRoutingMode.global,
          ),
        );
        connectHost = '127.0.0.1';
        connectPort = await tempRelay.ensureForceUpstreamPort();
      }

      dio = DioFactory.createForConfig(
        NetworkConfig(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
          sendTimeout: const Duration(seconds: 10),
          proxyHost: connectHost,
          proxyPort: connectPort,
          allowBadCertificates: true,
          enableLog: false,
        ),
      );
      final resp = await dio
          .get<Object?>(
            testUrl,
            options: Options(
              validateStatus: (status) => status != null && status < 500,
              responseType: ResponseType.plain,
            ),
          )
          .timeout(const Duration(seconds: 15));
      sw.stop();
      if (mounted) {
        setState(() {
          _testSucceeded = true;
          _testStatusMessage =
              '测试成功（HTTP ${resp.statusCode ?? 200} · ${sw.elapsedMilliseconds}ms）';
        });
      }
      return true;
    } catch (e) {
      sw.stop();
      if (mounted) {
        setState(() {
          _testSucceeded = false;
          _testStatusMessage = '连接失败：${_describeError(e)}';
        });
      }
      return false;
    } finally {
      dio?.close(force: true);
      await tempRelay?.stop();
    }
  }

  Future<void> _testConnection() async {
    if (_testing) return;
    if (!_formKey.currentState!.validate()) return;
    final endpoint = ProxyUtils.parseProxyEndpoint(urlController.text.trim());
    if (endpoint == null) {
      KazumiDialog.showToast(message: '请输入有效的代理地址');
      return;
    }
    setState(() {
      _testing = true;
      _testSucceeded = null;
      _testStatusMessage = '正在通过 ${endpoint.toDisplayUrl()} 测试连通性...';
    });
    try {
      final ok = await _runConnectivityTest(endpoint);
      if (mounted) {
        KazumiDialog.showToast(
          message: ok ? '代理测试成功' : '代理连接失败，请检查地址与端口',
        );
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _saveAndTest() async {
    if (_testing) return;
    if (!_formKey.currentState!.validate()) return;
    final url = urlController.text.trim();
    final endpoint = ProxyUtils.parseProxyEndpoint(url);
    if (endpoint == null) {
      KazumiDialog.showToast(message: '请输入有效的代理地址');
      return;
    }

    setState(() {
      _testing = true;
      _testSucceeded = null;
      _testStatusMessage = '正在保存并测试 ${endpoint.toDisplayUrl()}...';
    });

    try {
      await GStorage.putSetting(SettingsKeys.proxyUrl, url);
      await GStorage.putSetting(
        SettingsKeys.proxyTestUrl,
        testUrlController.text.trim(),
      );
      await GStorage.putSetting(SettingsKeys.proxyConfigured, true);

      final ok = await _runConnectivityTest(endpoint);
      if (ok) {
        await GStorage.putSetting(SettingsKeys.proxyEnable, true);
      }
      await ProxyManager.applyProxyAsync();
      if (mounted) {
        KazumiDialog.showToast(
          message: ok
              ? '测试成功，已保存并启用代理'
              : '配置已保存，但测试地址未连通（如代理仅限特定视频源，可手动开启代理开关）',
        );
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  String _describeError(Object error) {
    if (error is DioException) {
      if (error.response?.statusCode != null) {
        return 'HTTP ${error.response!.statusCode}';
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return '连接超时';
      }
      return error.message ?? '无法连接代理服务器';
    }
    return error.toString();
  }

  void _applyPreset(String prefix) {
    final current = urlController.text.trim();
    if (current.isEmpty) {
      urlController.text = prefix;
    } else {
      final parsed = ProxyUtils.parseProxyEndpoint(current);
      if (parsed != null) {
        final scheme = prefix.split('://').first;
        urlController.text = '$scheme://${parsed.authority}';
      } else {
        urlController.text = prefix;
      }
    }
    urlController.selection = TextSelection.fromPosition(
      TextPosition(offset: urlController.text.length),
    );
  }

  InputDecoration _inputDecoration(
    KazumiThemeTokens tokens, {
    required String label,
    required String hint,
    String? helper,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      helperMaxLines: 2,
      filled: true,
      fillColor: tokens.surface2,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: tokens.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: tokens.accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: tokens.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: tokens.danger, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return SettingsDetailScaffold(
      title: const Text('代理服务器配置'),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: tokens.surface1,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: tokens.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: tokens.accentSoft,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.vpn_key_rounded,
                                size: 19,
                                color: tokens.accent,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                '上游节点连接信息',
                                style: textTheme.titleMedium?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: urlController,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13.5,
                            color: tokens.textPrimary,
                          ),
                          decoration: _inputDecoration(
                            tokens,
                            label: '代理地址',
                            hint:
                                'http://127.0.0.1:7890 或 socks5://127.0.0.1:1080',
                            helper:
                                '支持 HTTP / HTTPS / SOCKS5 及用户名密码认证（如 socks5://user:pass@127.0.0.1:1080）',
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return '请输入代理地址';
                            }
                            if (!ProxyUtils.isValidProxyUrl(value)) {
                              return '格式错误，请使用 http://host:port 或 socks5://host:port 格式';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final preset in [
                              ('HTTP (7890)', 'http://127.0.0.1:7890'),
                              ('SOCKS5 (1080)', 'socks5://127.0.0.1:1080'),
                              ('SOCKS5 (7890)', 'socks5://127.0.0.1:7890'),
                            ])
                              ActionChip(
                                backgroundColor: tokens.surface2,
                                side: BorderSide(color: tokens.hairline),
                                label: Text(
                                  preset.$1,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onPressed: () => _applyPreset(preset.$2),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        TextFormField(
                          controller: testUrlController,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13.5,
                            color: tokens.textPrimary,
                          ),
                          decoration: _inputDecoration(
                            tokens,
                            label: '测试地址（可选）',
                            hint: 'https://www.google.com',
                            helper:
                                '用于检测代理连通性，留空默认使用 https://www.google.com',
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_testStatusMessage != null) ...[
                    const SizedBox(height: 14),
                    Builder(
                      builder: (context) {
                        final statusColor = switch (_testSucceeded) {
                          true => tokens.healthy,
                          false => tokens.danger,
                          null => tokens.accent,
                        };
                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: statusColor.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            children: [
                              if (_testing)
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: statusColor,
                                  ),
                                )
                              else
                                Icon(
                                  _testSucceeded == true
                                      ? Icons.check_circle_outline_rounded
                                      : Icons.error_outline_rounded,
                                  size: 20,
                                  color: statusColor,
                                ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _testStatusMessage!,
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: tokens.accent,
                          foregroundColor: tokens.onAccent,
                          minimumSize: const Size(0, 44),
                        ),
                        onPressed: _testing ? null : _saveAndTest,
                        icon: const Icon(Icons.save_rounded, size: 18),
                        label: Text(_testing ? '测试中...' : '保存并测试'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          side: BorderSide(color: tokens.hairline),
                        ),
                        onPressed: _testing ? null : _testConnection,
                        icon: const Icon(Icons.network_check_rounded, size: 18),
                        label: const Text('仅测试连接'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          side: BorderSide(color: tokens.hairline),
                        ),
                        onPressed: _testing
                            ? null
                            : () => _saveOnly(autoEnableIfFirst: false),
                        icon: const Icon(Icons.save_outlined, size: 18),
                        label: const Text('直接保存'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
