import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fluffychat/features/subscription/repo_v2/claim_promo_code_repo.dart';
import 'package:fluffychat/features/subscription/repo_v2/products_request.dart';
import 'package:fluffychat/features/subscription/repo_v2/products_response.dart';
import 'package:fluffychat/features/subscription/repo_v2/validate_promo_code_repo.dart';
import 'package:fluffychat/features/subscription/repo_v2/validate_promo_code_request.dart';
import 'package:fluffychat/features/subscription/repo_v2/validate_promo_code_response.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/settings/settings_subscription/products_provider.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

typedef ValidationLoader = ValueNotifier<AsyncState<ValidatePromoCodeResponse>>;
typedef ClaimLoader = ValueNotifier<AsyncState<ClaimPromoCodeResponse>>;

class DiscountCodeViewModel {
  final String _userID;

  /// [initialCode] is the code a gift link carried in: it is validated at
  /// once, so the page opens on the plans with the discount applied and the
  /// field is never the first thing shown.
  DiscountCodeViewModel({required String userID, String? initialCode})
    : _userID = userID {
    _productsProvider.load(ProductsRequest(userID: _userID));
    if (initialCode != null) {
      _controller.text = initialCode;
      unawaited(validatePromoCode());
    }
  }

  final TextEditingController _controller = TextEditingController();
  final ValidationLoader _loader = ValidationLoader(AsyncIdle());
  final ClaimLoader _claimLoader = ClaimLoader(AsyncIdle());
  final ValueNotifier<ProductPlan?> _selectedSubscription = ValueNotifier(null);
  final ProductsProvider _productsProvider = ProductsProvider();

  int _generation = 0;
  bool _disposed = false;

  /// Set when the claim is handed to the browser (iOS), so Pro on return is
  /// read as that claim.
  bool webClaimOpened = false;

  TextEditingController get controller => _controller;
  ValidationLoader get loader => _loader;
  ClaimLoader get claimLoader => _claimLoader;
  ValueNotifier<ProductPlan?> get selectedSubscription => _selectedSubscription;

  ValueNotifier<AsyncState<List<ProductPlan>>> get productsNotifier =>
      _productsProvider.loader;

  String title(L10n l10n) => switch (_loader.value) {
    AsyncLoaded(value: final response) =>
      response.valid == true ? l10n.selectDiscountPlan : l10n.enterDiscountCode,
    _ => l10n.enterDiscountCode,
  };

  void dispose() {
    _disposed = true;
    _controller.dispose();
    _loader.dispose();
    _claimLoader.dispose();
    _selectedSubscription.dispose();
    _productsProvider.dispose();
  }

  void setSelectedSubscription(ProductPlan plan) =>
      _selectedSubscription.value = plan;

  void _setLoaderValue(
    int generation,
    AsyncState<ValidatePromoCodeResponse> value,
  ) {
    if (!_disposed && _generation == generation) {
      _loader.value = value;
    }
  }

  String get _code => _controller.text.trim();

  /// A blank code has nothing to validate; sending it reaches Stripe as an
  /// empty `code` and comes back as a 400 (CLIENT-ETQ).
  bool get canValidate => _code.isNotEmpty;

  Future<void> validatePromoCode() async {
    if (!canValidate) return;
    _generation++;
    final generation = _generation;
    _setLoaderValue(generation, AsyncLoading());
    webClaimOpened = false;
    if (!_disposed) _claimLoader.value = AsyncIdle();

    final result = await ValidatePromoCodeRepo.instance.get(
      ValidatePromoCodeRequest(userID: _userID, code: _code),
    );
    final response = result.result;
    _setLoaderValue(
      generation,
      response != null
          ? AsyncLoaded(response)
          : AsyncError(result.error ?? "Failed to validate promo code"),
    );
  }

  /// Claims a free-year code ([ValidatePromoCodeResponse.claimable]): Pro with
  /// no checkout (subscriptions.instructions.md § Gift link). [onGranted] runs
  /// after a grant, to refresh the subscription status.
  Future<void> claimFreePro({Future<void> Function()? onGranted}) async {
    if (!canValidate || _claimLoader.value is AsyncLoading) return;
    _claimLoader.value = AsyncLoading();
    final result = await ClaimPromoCodeRepo.instance.claim(
      ClaimPromoCodeRequest(userID: _userID, code: _code),
    );
    final response = result.result;
    if (response != null) {
      // The code is spent: a cached "valid" answer would offer it again if
      // the gift link is reopened. Cached answers are keyed by code and plan,
      // so all are dropped.
      unawaited(ValidatePromoCodeRepo.instance.clearCache());
      // The grant stands whether or not the page is still open, so the
      // entitlement refresh does not wait on it.
      final refresh = onGranted?.call();
      if (!_disposed) _claimLoader.value = AsyncLoaded(response);
      await refresh;
      return;
    }
    if (_disposed) return;
    _claimLoader.value = AsyncError(
      result.error ??
          const ClaimPromoCodeException(ClaimPromoCodeRefusal.failed),
    );
  }
}
