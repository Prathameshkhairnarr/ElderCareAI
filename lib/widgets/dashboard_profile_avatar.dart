import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_service.dart';

/// Shared invalidation signal after a photo is saved in Profile.
final profilePhotoRevision = ValueNotifier<int>(0);

class DashboardProfileAvatar extends StatefulWidget {
  final String phone, initials;
  final double radius;
  const DashboardProfileAvatar({
    super.key,
    required this.phone,
    required this.initials,
    this.radius = 22,
  });
  @override
  State<DashboardProfileAvatar> createState() => _DashboardProfileAvatarState();
}

class _DashboardProfileAvatarState extends State<DashboardProfileAvatar> {
  Uint8List? _bytes;
  int _epoch = 0;
  @override
  void initState() {
    super.initState();
    profilePhotoRevision.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(covariant DashboardProfileAvatar old) {
    super.didUpdateWidget(old);
    if (old.phone != widget.phone) {
      _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    Uint8List? bytes;
    try {
      final prefs = await SharedPreferences.getInstance();
      final path = prefs.getString('profile_image_${widget.phone}');
      if (path != null && await File(path).exists())
        bytes = await File(path).readAsBytes();
      if (bytes == null) {
        final encoded = await ApiService().getProfilePhoto();
        if (encoded != null && encoded.isNotEmpty)
          bytes = base64Decode(encoded);
      }
    } catch (_) {
      /* Keep the initials when neither cache nor server is available. */
    }
    if (mounted && epoch == _epoch) setState(() => _bytes = bytes);
  }

  @override
  void dispose() {
    profilePhotoRevision.removeListener(_load);
    ++_epoch;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: widget.radius,
    backgroundColor: Theme.of(
      context,
    ).colorScheme.primary.withValues(alpha: .16),
    child: ClipOval(
      child: _bytes == null
          ? Text(
              widget.initials,
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            )
          : Image.memory(
              _bytes!,
              width: widget.radius * 2,
              height: widget.radius * 2,
              fit: BoxFit.cover,
              errorBuilder: (_, error, stack) => Text(widget.initials),
            ),
    ),
  );
}
