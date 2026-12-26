import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class UpiAppInfo {
  final String packageName;
  final String appName;
  final Uint8List? iconBytes;

  const UpiAppInfo({
    required this.packageName,
    required this.appName,
    this.iconBytes,
  });

  factory UpiAppInfo.fromMap(Map<dynamic, dynamic> map) {
    final rawBytes = map['iconBytes'];
    Uint8List? icon;
    if (rawBytes is Uint8List) {
      icon = rawBytes;
    } else if (rawBytes is List<int>) {
      icon = Uint8List.fromList(rawBytes);
    }
    return UpiAppInfo(
      packageName: (map['packageName'] ?? '').toString(),
      appName: (map['appName'] ?? map['packageName'] ?? 'UPI App').toString(),
      iconBytes: icon,
    );
  }
}

enum UpiPaymentStatus {
  success,
  pending,
  failure,
  cancelled,
  launched,
}

class UpiPaymentRequest {
  final String upiId;
  final String payeeName;
  final double amount;
  final String transactionNote;
  final String transactionRef;
  final String currency;

  const UpiPaymentRequest({
    required this.upiId,
    required this.payeeName,
    required this.amount,
    required this.transactionNote,
    required this.transactionRef,
    this.currency = 'INR',
  });

  Uri toUri() {
    return Uri(
      scheme: 'upi',
      host: 'pay',
      queryParameters: {
        'pa': upiId.trim(),
        'pn': payeeName.trim().isEmpty ? 'Masjid Sandha' : payeeName.trim(),
        'am': amount.toStringAsFixed(2),
        'cu': currency,
        if (transactionNote.trim().isNotEmpty) 'tn': transactionNote.trim(),
        if (transactionRef.trim().isNotEmpty) 'tr': transactionRef.trim(),
      },
    );
  }
}

class UpiPaymentResult {
  final UpiPaymentStatus status;
  final String? txnId;
  final String? txnRef;
  final String? approvalRefNo;
  final String? responseCode;
  final String rawResponse;
  final String? message;

  const UpiPaymentResult({
    required this.status,
    this.txnId,
    this.txnRef,
    this.approvalRefNo,
    this.responseCode,
    this.rawResponse = '',
    this.message,
  });

  bool get isCompletedOrPending =>
      status == UpiPaymentStatus.success || status == UpiPaymentStatus.pending;

  String get backendStatus =>
      status == UpiPaymentStatus.success ? 'SUCCESS' : 'PENDING';
}

class UpiPaymentService {
  UpiPaymentService._();

  static final UpiPaymentService instance = UpiPaymentService._();
  static const MethodChannel _channel = MethodChannel('silah/upi');

  String generateTransactionRef({String prefix = 'SLH'}) {
    final now = DateTime.now();
    final ts =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final rand = (Random.secure().nextInt(9000) + 1000).toString();
    return '$prefix$ts$rand';
  }

  Future<List<UpiAppInfo>> getInstalledApps() async {
    if (!Platform.isAndroid) {
      return const [];
    }
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'getInstalledUpiApps',
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(UpiAppInfo.fromMap)
          .where((app) => app.packageName.isNotEmpty)
          .toList(growable: false);
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  Future<UpiPaymentResult> startTransaction(
    UpiPaymentRequest request, {
    String? packageName,
  }) async {
    if (!Platform.isAndroid) {
      return _launchFallbackUri(request);
    }

    try {
      final response = await _channel.invokeMapMethod<String, dynamic>(
        'startUpiTransaction',
        {
          'upiId': request.upiId,
          'payeeName': request.payeeName,
          'amount': request.amount.toStringAsFixed(2),
          'currency': request.currency,
          'transactionNote': request.transactionNote,
          'transactionRef': request.transactionRef,
          if (packageName != null && packageName.isNotEmpty)
            'packageName': packageName,
        },
      );

      if (response == null) {
        return UpiPaymentResult(
          status: UpiPaymentStatus.cancelled,
          txnRef: request.transactionRef,
          message: 'Payment was cancelled.',
        );
      }

      final rawStatus = (response['status'] ?? '').toString().toUpperCase();
      final status = switch (rawStatus) {
        'SUCCESS' => UpiPaymentStatus.success,
        'PENDING' => UpiPaymentStatus.pending,
        'CANCELLED' => UpiPaymentStatus.cancelled,
        _ => UpiPaymentStatus.failure,
      };

      return UpiPaymentResult(
        status: status,
        txnId: _nonEmpty(response['txnId']),
        txnRef: _nonEmpty(response['txnRef']) ?? request.transactionRef,
        approvalRefNo: _nonEmpty(response['approvalRefNo']),
        responseCode: _nonEmpty(response['responseCode']),
        rawResponse: (response['rawResponse'] ?? '').toString(),
      );
    } on PlatformException catch (e) {
      return UpiPaymentResult(
        status: UpiPaymentStatus.failure,
        txnRef: request.transactionRef,
        message: e.message ?? 'Could not complete UPI payment.',
      );
    } on MissingPluginException {
      return _launchFallbackUri(request);
    }
  }

  Future<UpiPaymentResult> _launchFallbackUri(UpiPaymentRequest request) async {
    final uri = request.toUri();
    final canOpen = await canLaunchUrl(uri);
    if (!canOpen) {
      return UpiPaymentResult(
        status: UpiPaymentStatus.failure,
        txnRef: request.transactionRef,
        message:
            'No UPI app could open this payment. Contact the masjid admin.',
      );
    }
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched) {
      return UpiPaymentResult(
        status: UpiPaymentStatus.failure,
        txnRef: request.transactionRef,
        message:
            'No UPI app could open this payment. Contact the masjid admin.',
      );
    }
    return UpiPaymentResult(
      status: UpiPaymentStatus.launched,
      txnRef: request.transactionRef,
      message:
          'Payment app opened with ₹${request.amount.toStringAsFixed(2)}. After paying, upload your receipt below.',
    );
  }

  String? _nonEmpty(dynamic value) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }
}
