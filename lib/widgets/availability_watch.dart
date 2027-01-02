import 'dart:async';

import 'package:flutter/widgets.dart';

import '../scope.dart';
import '../models/channel.dart';
import '../services/availability.dart';

/// Fait tester [channel] quand elle reste à l'écran, pas quand elle défile.
/// Pâlit [child] si elle est indisponible.
class AvailabilityWatch extends StatefulWidget {
  const AvailabilityWatch({
    super.key,
    required this.channel,
    required this.child,
  });

  final Channel channel;
  final Widget child;

  @override
  State<AvailabilityWatch> createState() => _AvailabilityWatchState();
}

class _AvailabilityWatchState extends State<AvailabilityWatch> {
  static const _delay = Duration(milliseconds: 600);

  late Availability _availability;
  bool _visible = false;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _availability = context.availability;
    // Les onglets cachés sont construits eux aussi.
    final visible = Visibility.of(context);
    if (visible == _visible) return;
    _visible = visible;
    visible ? _start() : _stop(widget.channel);
  }

  @override
  void didUpdateWidget(AvailabilityWatch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channel.key == widget.channel.key) return;
    _stop(oldWidget.channel);
    if (_visible) _start();
  }

  @override
  void dispose() {
    _stop(widget.channel);
    super.dispose();
  }

  void _start() =>
      _timer = Timer(_delay, () => _availability.want(widget.channel));

  void _stop(Channel channel) {
    _timer?.cancel();
    _availability.unwant(channel);
  }

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: _availability.isUnavailable(widget.channel) ? 0.55 : 1,
    child: widget.child,
  );
}
