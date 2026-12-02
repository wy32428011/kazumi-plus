import 'dart:math';

class _ParsedVersion {
  const _ParsedVersion(this.core, this.preRelease);

  final List<int> core;
  final List<String> preRelease;
}

_ParsedVersion? _parseVersion(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return null;
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  final plusIndex = value.indexOf('+');
  if (plusIndex != -1) {
    value = value.substring(0, plusIndex);
  }
  if (value.isEmpty) return null;

  String corePart = value;
  List<String> preRelease = const [];
  final dashIndex = value.indexOf('-');
  if (dashIndex != -1) {
    corePart = value.substring(0, dashIndex);
    final prePart = value.substring(dashIndex + 1);
    if (prePart.isEmpty) return null;
    preRelease = prePart.split('.');
    if (preRelease.any((segment) => segment.isEmpty)) return null;
  }

  final coreSegments = corePart.split('.');
  if (coreSegments.isEmpty) return null;
  final coreNumbers = <int>[];
  for (final segment in coreSegments) {
    final parsed = int.tryParse(segment);
    if (parsed == null || parsed < 0) return null;
    coreNumbers.add(parsed);
  }
  return _ParsedVersion(coreNumbers, preRelease);
}

int _comparePreRelease(List<String> local, List<String> remote) {
  if (local.isEmpty && remote.isEmpty) return 0;
  if (local.isEmpty) return 1;
  if (remote.isEmpty) return -1;

  final minLength = min(local.length, remote.length);
  for (var i = 0; i < minLength; i++) {
    if (local[i] == remote[i]) continue;
    final localNum = int.tryParse(local[i]);
    final remoteNum = int.tryParse(remote[i]);
    if (localNum != null && remoteNum != null) {
      return localNum.compareTo(remoteNum);
    }
    if (localNum != null) return -1;
    if (remoteNum != null) return 1;
    return local[i].compareTo(remote[i]);
  }
  return local.length.compareTo(remote.length);
}

int? compareVersions(String leftVersion, String rightVersion) {
  final left = _parseVersion(leftVersion);
  final right = _parseVersion(rightVersion);
  if (left == null || right == null) return null;

  final maxLength = max(left.core.length, right.core.length);
  for (var i = 0; i < maxLength; i++) {
    final leftSegment = i < left.core.length ? left.core[i] : 0;
    final rightSegment = i < right.core.length ? right.core[i] : 0;
    if (leftSegment != rightSegment) {
      return leftSegment.compareTo(rightSegment);
    }
  }
  return _comparePreRelease(left.preRelease, right.preRelease);
}

bool needUpdate(String localVersion, String remoteVersion) {
  final compared = compareVersions(localVersion, remoteVersion);
  return compared != null && compared < 0;
}
