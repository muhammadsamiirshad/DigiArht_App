import 'dart:io';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/env.dart';
import '../core/routing.dart';
import '../grading/demo_grader.dart';
import '../grading/model_client.dart';
import '../grading/price_engine.dart';
import 'models.dart';

/// All reads and writes of the app, with Supabase alone (no application server yet):
///   * data reads and simple changes under row-level security (INT-04);
///   * every marketplace and administrator action through a checked database function (0008 app_*), which
///     locks the listing and applies the same rules the server would (SEC-04, SEC-11);
///   * grading: your model endpoint (MODEL_API_URL, INT-01) or, until it is set, the labelled demo grader;
///   * price: the expert rules and the outlook model, on the phone (INT-02, FR-33).
class Repository {
  Repository(this.db);
  final SupabaseClient db;

  String get uid => db.auth.currentUser!.id;

  // ---------------- profile (UC-01) ----------------
  Future<Profile?> myProfile() async {
    final user = db.auth.currentUser;
    if (user == null) return null;
    final m = await db.from('profiles').select().eq('id', user.id).maybeSingle();
    return m == null ? null : Profile.fromMap(m);
  }

  /// FR-02, FR-04: one role, one phone. An email user also gives a contact number (FR-23).
  Future<void> createProfile({required UserRole role, required String name, String? district,
      required String language, String? deviceId, String? contactPhone}) async {
    await db.from('profiles').insert({
      'id': uid,
      'role': role.name,
      'full_name': name.trim(),
      'district': (district ?? '').trim().isEmpty ? null : district!.trim(),
      'language': language,
      'device_id': deviceId,
      if (contactPhone != null) 'contact_phone': contactPhone,
    });
  }

  Future<void> updateProfile({String? name, String? district, String? language, String? fcmToken,
      String? contactPhone, Map<String, dynamic>? notificationPrefs}) async {
    await db.from('profiles').update({
      if (name != null) 'full_name': name.trim(),
      if (district != null) 'district': district.trim().isEmpty ? null : district.trim(),
      if (language != null) 'language': language,
      if (fcmToken != null) 'fcm_token': fcmToken,
      if (contactPhone != null) 'contact_phone': contactPhone,
      if (notificationPrefs != null) 'notification_prefs': notificationPrefs,
    }).eq('id', uid);
  }

  // ---------------- sign in (FR-01): phone code, or email and password ----------------
  Future<void> sendPhoneCode(String phone) => db.auth.signInWithOtp(phone: phone);
  Future<void> verifyPhoneCode(String phone, String code) =>
      db.auth.verifyOTP(type: OtpType.sms, phone: phone, token: code);

  /// Returns true when the account is ready; false when Supabase sent a confirmation email first.
  Future<bool> signUpEmail(String email, String password) async {
    final r = await db.auth.signUp(email: email.trim().toLowerCase(), password: password);
    return r.session != null;
  }

  Future<void> signInEmail(String email, String password) =>
      db.auth.signInWithPassword(email: email.trim().toLowerCase(), password: password);

  Future<void> resendSignupEmail(String email) =>
      db.auth.resend(type: OtpType.signup, email: email.trim().toLowerCase());

  /// Password reset by a 6-digit code (the "Reset password" email template shows {{ .Token }}).
  Future<void> sendPasswordResetCode(String email) => db.auth.resetPasswordForEmail(email.trim().toLowerCase());

  Future<void> resetPasswordWithCode(String email, String code, String newPassword) async {
    await db.auth.verifyOTP(type: OtpType.recovery, email: email.trim().toLowerCase(), token: code.trim());
    await db.auth.updateUser(UserAttributes(password: newPassword));
  }

  Future<void> signOut() => db.auth.signOut();

  Future<AgentStatus?> myAgentStatus() async {
    final r = await db.rpc('my_agent_status');
    return r == null ? null : AgentStatus.fromMap(Map<String, dynamic>.from(r as Map));
  }

  /// Rules that change without an app release (NFR-10), from app_settings.
  Future<Map<String, dynamic>> appConfig() async {
    final rows = await db.from('app_settings').select('key, value');
    final st = {for (final r in rows) r['key'] as String: r['value']};
    num n(String k, num d) => st[k] is num ? st[k] as num : (num.tryParse('${st[k]}') ?? d);
    return {
      'photos_required': n('photos_required', 3).toInt(),
      'min_bid_increment': n('min_bid_increment', 10).toInt(),
      'max_bid': n('max_bid', 100000).toInt(),
      'fulfilment_window_hours': n('fulfilment_window_hours', 48).toInt(),
      'rate_stale_days': n('rate_stale_days', 2).toInt(),
      'min_app_version': '${st['min_app_version'] ?? '1.0.0'}',
      'apk_url': '${st['apk_url'] ?? ''}',
      'support_phone': '${st['support_phone'] ?? ''}',
      'support_email': '${st['support_email'] ?? ''}',
      'capture_preset': 'veryHigh',
      'upload_max_side': 1600,
      'level_tolerance_deg': 8,
      'model_connected': Env.modelConnected,
    };
  }

  Future<MarketRate?> latestRate() async {
    final rows = await db.rpc('latest_market_rate') as List;
    return rows.isEmpty ? null : MarketRate.fromMap(Map<String, dynamic>.from(rows.first as Map));
  }

  // ---------------- farmer: listings (UC-02..06) ----------------
  Future<List<Listing>> myListings() async {
    final rows = await db.from('listing_overview').select().eq('farmer_id', uid)
        .order('created_at', ascending: false).limit(100);
    return rows.map(Listing.fromMap).toList();
  }

  Future<Listing> listing(String id) async =>
      Listing.fromMap(await db.from('listing_overview').select().eq('id', id).single());

  Stream<List<Map<String, dynamic>>> listingChanges(String id) =>
      db.from('listings').stream(primaryKey: ['id']).eq('id', id);

  /// FR-05, FR-06: a new listing starts as a Draft (NFR-09: nothing is lost if grading fails).
  Future<String> createDraft({required double quantityKg, required int minPrice, required String transportTerms,
      String? notes, required double lat, required double lng, String? locationLabel}) async {
    final row = await db.from('listings').insert({
      'farmer_id': uid,
      'quantity_kg': quantityKg,
      'min_price': minPrice,
      'transport_terms': transportTerms,
      'notes': (notes ?? '').trim().isEmpty ? null : notes!.trim(),
      'location': 'SRID=4326;POINT($lng $lat)',
      'location_label': locationLabel,
    }).select('id').single();
    return row['id'] as String;
  }

  Future<void> deleteDraft(String id) => db.from('listings').delete().eq('id', id);

  /// Wireframe (f): the farmer may change the transport terms of an Active listing.
  Future<void> updateTransportTerms(String id, String terms) =>
      db.from('listings').update({'transport_terms': terms}).eq('id', id);

  // ---------------- grading and price (UC-03, UC-04) ----------------
  /// Grades photos with your model endpoint, or with the demo grader while MODEL_API_URL is empty.
  /// Photos are graded one at a time (one request per photo), then combined (FR-32).
  Future<CombinedGrade> gradePhotos(List<Uint8List> photos) async {
    final rate = Env.modelConnected ? await latestRate() : null;
    final target = Env.modelConnected ? null : DemoGrader.nextTarget();   // demo: one grade per listing
    final out = <PhotoGrade>[];
    for (final p in photos) {
      out.add(Env.modelConnected
          ? await ModelClient.gradePhoto(p, rateLow: rate?.low, rateHigh: rate?.high,
              rateDate: rate == null ? null : rate.date.toIso8601String().substring(0, 10))
          : await DemoGrader.gradePhoto(p, target: target));
    }
    return CombinedGrade(out, demo: !Env.modelConnected);
  }

  /// UC-03 / INT-01, DIR-03: grade the photos, keep them with the listing (DIR-05, SEC-07) and save the grade
  /// once (FR-11). A failure leaves the listing as a draft (NFR-09).
  Future<GradingResult> gradeListing(String listingId, List<Uint8List> photos, Map<String, dynamic> meta) async {
    final started = DateTime.now();
    final g = await gradePhotos(photos);
    final captured = (meta['captured_at'] as List?) ?? const [];
    final images = <Map<String, dynamic>>[];
    final stamp = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < photos.length; i++) {
      final path = '$uid/$listingId/$stamp-${i + 1}.jpg';
      await db.storage.from('grain-photos').uploadBinary(path, photos[i],
          fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
      images.add({'path': path, 'captured_at': i < captured.length ? captured[i] : null, 'device_model': meta['device_model']});
    }
    await db.rpc('app_save_grade', params: {
      'p_listing': listingId,
      'p_model_version': g.modelVersion,
      'p_grade': g.grade,
      'p_quality': g.qualityScore,
      'p_probabilities': g.probs,
      'p_flags': g.flags,
      'p_sample_predictions': g.samplePredictions,
      'p_images': images,
    });
    _lastGrades[listingId] = g;
    return GradingResult({'listing_id': listingId,
      ...g.toReply(latencyMs: DateTime.now().difference(started).inMilliseconds)});
  }

  final _lastGrades = <String, CombinedGrade>{};

  /// The price for graded probabilities at a place (UC-04). Uses the endpoint's own price only when one photo was
  /// graded and the endpoint priced it; otherwise the expert rules on the phone, from the same rate.
  Future<Map<String, dynamic>> priceFor(Map<String, double> probs, {double? lat, double? lng, CombinedGrade? graded}) async {
    final inputs = MarketInputs(Map<String, dynamic>.from(
        await db.rpc('app_market_inputs', params: {'p_lat': lat, 'p_lng': lng}) as Map));
    final outlook = await Outlook.load();
    final est = PriceEngine.estimate(probs, inputs, outlook);
    final one = graded != null && graded.photos.length == 1 ? graded.photos.first : null;
    if (one?.price != null && est['available'] == true) {
      est['price_low'] = one!.price!['low'];
      est['price_high'] = one.price!['high'];
      est['data_source'] = 'model_api';
      if (one.outlook != null) est['outlook_from_model'] = one.outlook;
    }
    return est;
  }

  /// Quick grain check: grade and price, nothing saved.
  Future<Map<String, dynamic>> gradeCheck(List<Uint8List> photos) async {
    final started = DateTime.now();
    final g = await gradePhotos(photos);
    final price = await priceFor(g.probs, graded: g);
    return {...g.toReply(latencyMs: DateTime.now().difference(started).inMilliseconds), 'price': price, 'saved': false};
  }

  /// UC-04 / INT-02: price the graded listing at its nearest market and save the estimate (NFR-11).
  Future<PriceEstimate> priceListing(String listingId) async {
    final g = await db.from('grade_results').select('probabilities').eq('listing_id', listingId).maybeSingle();
    if (g == null) throw PostgrestException(message: 'LISTING_NOT_GRADED');
    final probs = (g['probabilities'] as Map).map((k, v) => MapEntry(k as String, (v as num).toDouble()));
    final at = Map<String, dynamic>.from(await db.rpc('app_transport_point', params: {'p_listing': listingId}) as Map);
    final est = await priceFor(probs, lat: (at['lat'] as num).toDouble(), lng: (at['lng'] as num).toDouble(),
        graded: _lastGrades[listingId]);
    if (est['available'] != true) throw PostgrestException(message: 'NO_MARKET_DATA');
    final id = await db.rpc('app_save_price_estimate', params: {
      'p_listing': listingId,
      'p_market': est['market_id'],
      'p_rate': est['rate_id'],
      'p_low': est['price_low'],
      'p_high': est['price_high'],
      'p_factors': est['factors'],
      'p_is_stale': est['is_stale'],
      'p_model_version': est['model_version'],
      'p_result': est,
    });
    return PriceEstimate({...est, 'estimate_id': id});
  }

  /// Wakes a sleeping model server (a free Space takes a while to load its models). Errors are ignored.
  Future<void> wakeModel() async {
    if (!Env.modelConnected) return;
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
      final req = await client.getUrl(Uri.parse(Env.modelApiUrl).replace(path: '/'));
      await (await req.close()).drain<void>().timeout(const Duration(seconds: 60));
      client.close(force: true);
    } catch (_) {}
  }

  /// Model connection check for the settings screen: the endpoint answers (any HTTP reply counts).
  Future<bool> modelReachable() async {
    if (!Env.modelConnected) return false;
    try {
      final uri = Uri.parse(Env.modelApiUrl);
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
      final req = await client.getUrl(uri.replace(path: '/'));
      final res = await req.close().timeout(const Duration(seconds: 30));
      client.close(force: true);
      return res.statusCode > 0;
    } catch (_) {
      return false;
    }
  }

  Future<PriceEstimate?> latestPriceEstimate(String listingId) async {
    final m = await db.from('price_estimates').select('result').eq('listing_id', listingId)
        .order('created_at', ascending: false).limit(1).maybeSingle();
    return m == null ? null : PriceEstimate(Map<String, dynamic>.from(m['result'] as Map));
  }

  Future<void> publish(String listingId) => db.rpc('app_publish_listing', params: {'p_listing': listingId});
  Future<void> withdraw(String listingId) => db.rpc('app_withdraw_listing', params: {'p_listing': listingId});

  Future<List<FarmerBid>> bidsOnMyListing(String listingId) async {
    final rows = await db.rpc('listing_bids', params: {'p_listing': listingId}) as List;
    return rows.map((r) => FarmerBid.fromMap(Map<String, dynamic>.from(r as Map))).toList();
  }

  /// FR-14: any change to this listing's bids
  Stream<List<Map<String, dynamic>>> bidChanges(String listingId) =>
      db.from('bids').stream(primaryKey: ['id']).eq('listing_id', listingId);

  Future<Map<String, dynamic>> acceptBid(String listingId, String bidId) async => Map<String, dynamic>.from(
      await db.rpc('app_accept_bid', params: {'p_listing': listingId, 'p_bid': bidId}) as Map);

  /// Short-lived links to a listing's photos (PR-03): the farmer, agents while Active, the deal's agent.
  Future<List<String>> listingPhotoUrls(String listingId) async {
    final paths = ((await db.rpc('app_photo_paths', params: {'p_listing': listingId}) as List?) ?? const [])
        .whereType<String>().toList();
    if (paths.isEmpty) return const [];
    final signed = await db.storage.from('grain-photos').createSignedUrls(paths, 600);
    return signed.map((s) => s.signedUrl).toList();
  }

  // ---------------- agent (UC-09..12) ----------------
  Future<List<MarketListing>> nearby({required double lat, required double lng, required double radiusKm,
      double? minQty, double? maxQty, List<String>? grades}) async {
    final rows = await db.rpc('nearby_listings', params: {
      'p_lat': lat,
      'p_lng': lng,
      'p_radius_km': radiusKm,
      'p_min_qty': minQty,
      'p_max_qty': maxQty,
      'p_grades': (grades == null || grades.isEmpty || grades.length == 3) ? null : grades,
    }) as List;
    return rows.map((r) => MarketListing.fromMap(Map<String, dynamic>.from(r as Map))).toList();
  }

  Future<MarketListing?> marketListing(String id) async {
    final m = await db.from('market_listings').select().eq('listing_id', id).maybeSingle();
    return m == null ? null : MarketListing.fromMap(m);
  }

  Stream<List<Map<String, dynamic>>> marketListingChanges(String id) =>
      db.from('market_listings').stream(primaryKey: ['listing_id']).eq('listing_id', id);

  /// UC-12: checked and saved in one locked transaction (SEC-04).
  Future<Map<String, dynamic>> placeBid(String listingId, int amount) async => Map<String, dynamic>.from(
      await db.rpc('app_place_bid', params: {'p_listing': listingId, 'p_amount': amount}) as Map);

  Future<List<MyBid>> myBids() async {
    final rows = await db.rpc('my_bids') as List;
    return rows.map((r) => MyBid.fromMap(Map<String, dynamic>.from(r as Map))).toList();
  }

  /// UC-11 / FR-20: road distance from the agent to the listing's rough location (PR-02; the exact one after a
  /// deal) by OpenRouteService, or 1.3 x the straight line when no routing key is set.
  Future<RoadDistance> roadDistanceTo(String listingId, double lat, double lng) async {
    final p = Map<String, dynamic>.from(await db.rpc('app_transport_point', params: {'p_listing': listingId}) as Map);
    return RoadDistance.between(lat, lng, (p['lat'] as num).toDouble(), (p['lng'] as num).toDouble());
  }

  Future<Map<String, dynamic>> transportEstimate(String listingId, double lat, double lng, double ratePerKm) async {
    final d = await roadDistanceTo(listingId, lat, lng);
    return {'distance_km': d.km, 'rate_per_km': ratePerKm, 'cost': (d.km * ratePerKm).round(),
      'approximate': d.approximate, 'provider': d.provider};
  }

  static double haversineKm(double lat1, double lng1, double lat2, double lng2) =>
      RoadDistance.haversineKm(lat1, lng1, lat2, lng2);

  /// FR-17 (screens 06-08): business details, CNIC number and live photos (CNIC front and back, optional
  /// selfie with the card) go to the private bucket agent-docs/<uid>/..., then the submission is pending.
  Future<void> submitKyc({required String businessName, required String marketName, required String cnic,
      required Map<String, Uint8List> docs}) async {
    final paths = <String>[];
    final stamp = DateTime.now().millisecondsSinceEpoch;
    for (final e in docs.entries) {
      final path = '$uid/${e.key}-$stamp.jpg';
      await db.storage.from('agent-docs').uploadBinary(path, e.value,
          fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));   // new name each time
      paths.add(path);
    }
    await db.rpc('submit_verification_kyc', params: {
      'p_business_name': businessName.trim(),
      'p_market_name': marketName.trim(),
      'p_cnic': cnic,
      'p_paths': paths,
    });
  }

  Future<KycSubmission?> latestKyc() async {
    final m = await db.from('verification_submissions').select().eq('agent_id', uid)
        .order('submitted_at', ascending: false).limit(1).maybeSingle();
    return m == null ? null : KycSubmission.fromMap(m);
  }

  /// Short-lived links to the agent's own documents (agent-docs is private).
  Future<List<String>> kycDocUrls(List<String> paths) async {
    if (paths.isEmpty) return const [];
    final signed = await db.storage.from('agent-docs').createSignedUrls(paths, 600);
    return signed.map((s) => s.signedUrl).toList();
  }

  // ---------------- market data (screen 40, DIR-04) ----------------
  Future<List<PricePoint>> priceHistory({String? market, int months = 12}) async {
    final rows = await db.rpc('market_price_history', params: {'p_market': market, 'p_months': months}) as List;
    return rows.map((r) {
      final m = Map<String, dynamic>.from(r as Map);
      return PricePoint(DateTime.parse(m['price_date'] as String), (m['price'] as num).toDouble());
    }).toList();
  }

  Future<List<MarketBoardRow>> priceBoard() async {
    final rows = await db.rpc('market_price_board') as List;
    return rows.map((r) => MarketBoardRow.fromMap(Map<String, dynamic>.from(r as Map))).toList();
  }

  /// FR-26: the agent's own penalties, newest first (screen 23).
  Future<List<Map<String, dynamic>>> myPenalties() async {
    final rows = await db.from('penalties').select('id, deal_id, reason, suspended_until, created_at')
        .eq('agent_id', uid).order('created_at', ascending: false).limit(20);
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  // ---------------- deals (UC-07, UC-08) ----------------
  Future<List<Deal>> myDeals() async {
    final rows = await db.from('deals').select().or('farmer_id.eq.$uid,agent_id.eq.$uid')
        .order('created_at', ascending: false).limit(100);
    return rows.map(Deal.fromMap).toList();
  }

  Future<Deal?> dealForListing(String listingId) async {
    final m = await db.from('deals').select().eq('listing_id', listingId)
        .order('created_at', ascending: false).limit(1).maybeSingle();
    return m == null ? null : Deal.fromMap(m);
  }

  Future<Deal> deal(String id) async => Deal.fromMap(await db.from('deals').select().eq('id', id).single());

  Stream<List<Map<String, dynamic>>> dealChanges(String id) => db.from('deals').stream(primaryKey: ['id']).eq('id', id);

  Future<Map<String, dynamic>?> dealContacts(String dealId) async {
    final r = await db.rpc('deal_contacts', params: {'p_deal': dealId});
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  }

  Future<void> confirmDeal(String dealId) => db.rpc('app_confirm_deal', params: {'p_deal': dealId});
  Future<void> reportNonFulfilment(String dealId, String reason) =>
      db.rpc('app_report_non_fulfilment', params: {'p_deal': dealId, 'p_reason': reason});

  // ---------------- notifications (FR-28) ----------------
  Stream<List<AppNotification>> notifications() => db
      .from('notifications')
      .stream(primaryKey: ['id'])
      .eq('user_id', uid)
      .order('created_at', ascending: false)
      .limit(100)
      .map((rows) => rows.map(AppNotification.fromMap).toList());

  Future<void> markRead(int id) =>
      db.from('notifications').update({'read_at': DateTime.now().toUtc().toIso8601String()}).eq('id', id);

  Future<void> markAllRead() => db.from('notifications').update({'read_at': DateTime.now().toUtc().toIso8601String()})
      .eq('user_id', uid).isFilter('read_at', null);
}
