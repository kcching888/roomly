import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

@JS('roomlyMountStripeCheckout')
external void _mountStripeCheckout(
  web.HTMLElement element,
  JSString publishableKey,
  JSString stripeAccountId,
  JSString clientSecret,
  JSFunction onComplete,
  JSFunction onError,
);

@JS('roomlyUnmountStripeCheckout')
external void _unmountStripeCheckout();

int _viewCounter = 0;

Widget buildEmbeddedStripeCheckout({
  required String publishableKey,
  required String stripeAccountId,
  required String clientSecret,
  required VoidCallback onComplete,
  required void Function(String error) onError,
}) {
  return _EmbeddedStripeCheckoutView(
    publishableKey: publishableKey,
    stripeAccountId: stripeAccountId,
    clientSecret: clientSecret,
    onComplete: onComplete,
    onError: onError,
  );
}

class _EmbeddedStripeCheckoutView extends StatefulWidget {
  const _EmbeddedStripeCheckoutView({
    required this.publishableKey,
    required this.stripeAccountId,
    required this.clientSecret,
    required this.onComplete,
    required this.onError,
  });

  final String publishableKey;
  final String stripeAccountId;
  final String clientSecret;
  final VoidCallback onComplete;
  final void Function(String error) onError;

  @override
  State<_EmbeddedStripeCheckoutView> createState() =>
      _EmbeddedStripeCheckoutViewState();
}

class _EmbeddedStripeCheckoutViewState
    extends State<_EmbeddedStripeCheckoutView> {
  late final String _viewType;

  @override
  void initState() {
    super.initState();
    _viewType = 'roomly-stripe-checkout-${_viewCounter++}';

    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      final container = web.document.createElement('div') as web.HTMLDivElement;
      container.style.width = '100%';
      container.style.height = '100%';
      container.style.overflowY = 'auto';

      Future<void>.microtask(() {
        _mountStripeCheckout(
          container,
          widget.publishableKey.toJS,
          widget.stripeAccountId.toJS,
          widget.clientSecret.toJS,
          (() {
            widget.onComplete();
          }).toJS,
          ((JSString message) {
            widget.onError(message.toDart);
          }).toJS,
        );
      });

      return container;
    });
  }

  @override
  void dispose() {
    _unmountStripeCheckout();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewType);
  }
}
