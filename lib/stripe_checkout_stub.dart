import 'package:flutter/material.dart';

Widget buildEmbeddedStripeCheckout({
  required String publishableKey,
  required String stripeAccountId,
  required String clientSecret,
  required VoidCallback onComplete,
  required void Function(String error) onError,
}) {
  return const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Text('Embedded Stripe Checkout is only supported on Flutter Web.'),
    ),
  );
}
