import 'package:flutter/material.dart';

import 'stripe_checkout_stub.dart'
    if (dart.library.js_interop) 'stripe_checkout_web.dart' as checkout_impl;

class StripeCheckoutScreen extends StatefulWidget {
  const StripeCheckoutScreen({
    super.key,
    required this.publishableKey,
    required this.stripeAccountId,
    required this.clientSecret,
  });

  final String publishableKey;
  final String stripeAccountId;
  final String clientSecret;

  @override
  State<StripeCheckoutScreen> createState() => _StripeCheckoutScreenState();
}

class _StripeCheckoutScreenState extends State<StripeCheckoutScreen> {
  String? _error;

  void _handleComplete() {
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  void _handleError(String message) {
    if (!mounted) return;
    setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Complete payment'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                          const SizedBox(height: 16),
                          OutlinedButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('Back to bookings'),
                          ),
                        ],
                      ),
                    )
                  : SizedBox.expand(
                      child: checkout_impl.buildEmbeddedStripeCheckout(
                        publishableKey: widget.publishableKey,
                        stripeAccountId: widget.stripeAccountId,
                        clientSecret: widget.clientSecret,
                        onComplete: _handleComplete,
                        onError: _handleError,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
