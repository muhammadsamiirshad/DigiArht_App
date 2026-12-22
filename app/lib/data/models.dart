/// Data read from Supabase. Field names follow the database (design document Fig. 4.18).
library;

DateTime? _dt(dynamic v) => v == null ? null : DateTime.parse(v as String);
int? _int(dynamic v) => v == null ? null : (v as num).round();
double? _dbl(dynamic v) => v == null ? null : (v as num).toDouble();

enum UserRole { farmer, agent, admin }

/// Listing states (state machine, Fig. 4.6)
class ListingStatus {
  static const draft = 'draft', active = 'active', inFulfilment = 'in_fulfilment', completed = 'completed',
      withdrawn = 'withdrawn';
}

class Profile {
  Profile({required this.id, required this.role, required this.fullName, this.phone, this.district,
      required this.language, this.suspendedUntil, this.suspendedReason, required this.verified,
      required this.rating, this.businessName, this.marketName, this.email, this.contactPhone,
      this.notificationPrefs = const {}, this.completedDeals = 0, this.failedDeals = 0, this.createdAt});
  final String id;
  final UserRole role;
  final String fullName;
  final String? phone;
  final String? district;
  final String language;
  final DateTime? suspendedUntil;
  final String? suspendedReason;
  final bool verified;
  final double rating;
  final String? businessName;
  final String? marketName;
  final String? email;
  final String? contactPhone;
  final Map<String, dynamic> notificationPrefs;
  final int completedDeals;
  final int failedDeals;
  final DateTime? createdAt;

  /// The number the other side of a deal calls (FR-23): the sign-in phone, or an email user's contact number.
  String? get contactNumber => (phone ?? '').isNotEmpty ? phone : contactPhone;

  /// Notification group switched on? (screen 27; everything is on until the user turns it off)
  bool notifies(String group) => notificationPrefs[group] != false;

  bool get isSuspended => suspendedUntil != null && suspendedUntil!.isAfter(DateTime.now());

  factory Profile.fromMap(Map<String, dynamic> m) => Profile(
        id: m['id'] as String,
        role: UserRole.values.byName(m['role'] as String),
        fullName: m['full_name'] as String,
        phone: m['phone'] as String?,
        district: m['district'] as String?,
        language: (m['language'] as String?) ?? 'ur',
        suspendedUntil: _dt(m['suspended_until']),
        suspendedReason: m['suspended_reason'] as String?,
        verified: m['verified'] == true,
        rating: _dbl(m['rating']) ?? 5,
        businessName: m['business_name'] as String?,
        marketName: m['market_name'] as String?,
        email: m['email'] as String?,
        contactPhone: m['contact_phone'] as String?,
        notificationPrefs: Map<String, dynamic>.from((m['notification_prefs'] as Map?) ?? const {}),
        completedDeals: _int(m['completed_deals']) ?? 0,
        failedDeals: _int(m['failed_deals']) ?? 0,
        createdAt: _dt(m['created_at']),
      );
}

/// The agent's latest identity check (FR-17, screens 09-11, 26).
class KycSubmission {
  KycSubmission({required this.id, required this.status, this.note, this.businessName, this.marketName,
      this.cnicNumber, required this.documentPaths, required this.submittedAt, this.reviewedAt});
  final String id;
  final String status; // pending | approved | rejected
  final String? note;
  final String? businessName;
  final String? marketName;
  final String? cnicNumber;
  final List<String> documentPaths;
  final DateTime submittedAt;
  final DateTime? reviewedAt;

  /// "35202-*******-1"
  String? get maskedCnic => cnicNumber == null || cnicNumber!.length != 15
      ? cnicNumber
      : '${cnicNumber!.substring(0, 6)}*******${cnicNumber!.substring(13)}';

  factory KycSubmission.fromMap(Map<String, dynamic> m) => KycSubmission(
        id: m['id'] as String,
        status: m['status'] as String,
        note: m['note'] as String?,
        businessName: m['business_name'] as String?,
        marketName: m['market_name'] as String?,
        cnicNumber: m['cnic_number'] as String?,
        documentPaths: ((m['document_paths'] as List?) ?? const []).cast<String>(),
        submittedAt: _dt(m['submitted_at'])!,
        reviewedAt: _dt(m['reviewed_at']),
      );
}

/// One point of a market's stored price history (AMIS, DIR-04).
class PricePoint {
  PricePoint(this.date, this.price);
  final DateTime date;
  final double price;
}

/// A market on the price board (screen 40).
class MarketBoardRow {
  MarketBoardRow({required this.market, this.district, required this.priceDate, required this.price, this.previous,
      this.rateLow, this.rateHigh, this.rateDate});
  final String market;
  final String? district;
  final DateTime priceDate;
  final double price;
  final double? previous;
  final int? rateLow;
  final int? rateHigh;
  final DateTime? rateDate;

  double? get changePct => previous == null || previous == 0 ? null : (price - previous!) / previous! * 100;

  factory MarketBoardRow.fromMap(Map<String, dynamic> m) => MarketBoardRow(
        market: m['market'] as String,
        district: m['district'] as String?,
        priceDate: DateTime.parse(m['price_date'] as String),
        price: _dbl(m['price'])!,
        previous: _dbl(m['previous']),
        rateLow: _int(m['rate_low']),
        rateHigh: _int(m['rate_high']),
        rateDate: m['rate_date'] == null ? null : DateTime.parse(m['rate_date'] as String),
      );
}

/// rpc my_agent_status(): verification, rating, penalty (FR-17, FR-26)
class AgentStatus {
  AgentStatus({required this.verified, required this.rating, required this.completed, required this.failed,
      this.penalisedUntil, this.submissionStatus, this.submissionNote});
  final bool verified;
  final double rating;
  final int completed;
  final int failed;
  final DateTime? penalisedUntil;
  final String? submissionStatus; // null | pending | approved | rejected
  final String? submissionNote;

  bool get isPenalised => penalisedUntil != null && penalisedUntil!.isAfter(DateTime.now());
  bool get canBid => verified && !isPenalised;

  factory AgentStatus.fromMap(Map<String, dynamic> m) {
    final s = m['submission'] as Map?;
    return AgentStatus(
      verified: m['verified'] == true,
      rating: _dbl(m['rating']) ?? 5,
      completed: _int(m['completed_deals']) ?? 0,
      failed: _int(m['failed_deals']) ?? 0,
      penalisedUntil: _dt(m['penalised_until']),
      submissionStatus: s?['status'] as String?,
      submissionNote: s?['note'] as String?,
    );
  }
}

class GradeFlags {
  GradeFlags(this.lowConfidence, this.moldWarning, this.photosDisagree, [this.demo = false]);
  final bool lowConfidence;
  final bool moldWarning;
  final bool photosDisagree;
  /// Test data graded before the live grading API existed (shown with a DEMO tag so it is never taken as real).
  final bool demo;

  factory GradeFlags.fromMap(dynamic m) {
    final map = (m is Map) ? m : const {};
    return GradeFlags(map['low_confidence'] == true, map['mold_warning'] == true, map['photos_disagree'] == true,
        map['demo'] == true);
  }
}

/// A farmer's own listing with its grade and latest price (view listing_overview).
class Listing {
  Listing({required this.id, required this.quantityKg, required this.minPrice, required this.transportTerms,
      this.notes, this.locationLabel, required this.status, this.grade, this.qualityScore, required this.flags,
      this.priceLow, this.priceHigh, this.priceIsStale = false, this.highestBid, required this.bidCount,
      required this.createdAt, this.modelVersion});
  final String id;
  final double quantityKg;
  final int minPrice;
  final String transportTerms; // farmer_delivers | buyer_collects
  final String? notes;
  final String? locationLabel;
  final String status;
  final String? grade; // good | medium | moldy
  final double? qualityScore;
  final GradeFlags flags;
  final int? priceLow;
  final int? priceHigh;
  final bool priceIsStale;
  final int? highestBid;
  final int bidCount;
  final DateTime createdAt;
  final String? modelVersion;

  bool get isGraded => grade != null;

  factory Listing.fromMap(Map<String, dynamic> m) => Listing(
        id: m['id'] as String,
        quantityKg: _dbl(m['quantity_kg'])!,
        minPrice: _int(m['min_price'])!,
        transportTerms: m['transport_terms'] as String,
        notes: m['notes'] as String?,
        locationLabel: m['location_label'] as String?,
        status: m['status'] as String,
        grade: m['grade'] as String?,
        qualityScore: _dbl(m['quality_score']),
        flags: GradeFlags.fromMap(m['grade_flags']),
        priceLow: _int(m['price_low']),
        priceHigh: _int(m['price_high']),
        priceIsStale: m['price_is_stale'] == true,
        highestBid: _int(m['highest_bid']),
        bidCount: _int(m['bid_count']) ?? 0,
        createdAt: _dt(m['created_at'])!,
        modelVersion: m['grade_model_version'] as String?,
      );
}

/// What agents see of an active listing (market_listings / rpc nearby_listings).
class MarketListing {
  MarketListing({required this.id, required this.quantityKg, required this.minPrice, required this.transportTerms,
      this.grade, this.qualityScore, required this.flags, this.priceLow, this.priceHigh, required this.lat,
      required this.lng, this.district, this.highestBid, required this.bidCount, this.publishedAt, this.distanceKm});
  final String id;
  final double quantityKg;
  final int minPrice;
  final String transportTerms;
  final String? grade;
  final double? qualityScore;
  final GradeFlags flags;
  final int? priceLow;
  final int? priceHigh;
  final double lat;
  final double lng;
  final String? district;
  final int? highestBid;
  final int bidCount;
  final DateTime? publishedAt;
  final double? distanceKm;

  factory MarketListing.fromMap(Map<String, dynamic> m) => MarketListing(
        id: (m['listing_id'] ?? m['id']) as String,
        quantityKg: _dbl(m['quantity_kg'])!,
        minPrice: _int(m['min_price'])!,
        transportTerms: m['transport_terms'] as String,
        grade: m['grade'] as String?,
        qualityScore: _dbl(m['quality_score']),
        flags: GradeFlags.fromMap(m['grade_flags']),
        priceLow: _int(m['price_low']),
        priceHigh: _int(m['price_high']),
        lat: _dbl(m['approx_lat'])!,
        lng: _dbl(m['approx_lng'])!,
        district: m['district'] as String?,
        highestBid: _int(m['highest_bid']),
        bidCount: _int(m['bid_count']) ?? 0,
        publishedAt: _dt(m['published_at']),
        distanceKm: _dbl(m['distance_km']),
      );
}

/// A bid as the farmer sees it (rpc listing_bids): amount and track record, no name (FR-22).
class FarmerBid {
  FarmerBid({required this.id, required this.amount, required this.status, required this.placedAt,
      required this.rating, required this.completed, required this.failed, required this.label});
  final String id;
  final int amount;
  final String status;
  final DateTime placedAt;
  final double rating;
  final int completed;
  final int failed;
  final String label;

  factory FarmerBid.fromMap(Map<String, dynamic> m) => FarmerBid(
        id: m['bid_id'] as String,
        amount: _int(m['amount_per_40kg'])!,
        status: m['status'] as String,
        placedAt: _dt(m['placed_at'])!,
        rating: _dbl(m['agent_rating']) ?? 5,
        completed: _int(m['agent_completed']) ?? 0,
        failed: _int(m['agent_failed']) ?? 0,
        label: m['bidder_label'] as String,
      );
}

/// An agent's own bid (rpc my_bids).
class MyBid {
  MyBid({required this.id, required this.listingId, required this.amount, required this.status,
      required this.placedAt, required this.isHighest, required this.listingStatus, this.grade, required this.quantityKg});
  final String id;
  final String listingId;
  final int amount;
  final String status; // active | accepted | closed
  final DateTime placedAt;
  final bool isHighest;
  final String listingStatus;
  final String? grade;
  final double quantityKg;

  factory MyBid.fromMap(Map<String, dynamic> m) => MyBid(
        id: m['bid_id'] as String,
        listingId: m['listing_id'] as String,
        amount: _int(m['amount_per_40kg'])!,
        status: m['status'] as String,
        placedAt: _dt(m['placed_at'])!,
        isHighest: m['is_highest'] == true,
        listingStatus: m['listing_status'] as String,
        grade: m['grade'] as String?,
        quantityKg: _dbl(m['quantity_kg']) ?? 0,
      );
}

class Deal {
  Deal({required this.id, required this.listingId, required this.farmerId, required this.agentId,
      required this.price, required this.quantityKg, required this.status, required this.windowEndsAt,
      required this.farmerConfirmed, required this.agentConfirmed, this.reportReason, required this.createdAt});
  final String id;
  final String listingId;
  final String farmerId;
  final String agentId;
  final int price;
  final double quantityKg;
  final String status; // in_fulfilment | completed | failed | expired
  final DateTime windowEndsAt;
  final bool farmerConfirmed;
  final bool agentConfirmed;
  final String? reportReason;
  final DateTime createdAt;

  bool get isOpen => status == 'in_fulfilment' && windowEndsAt.isAfter(DateTime.now());

  factory Deal.fromMap(Map<String, dynamic> m) => Deal(
        id: m['id'] as String,
        listingId: m['listing_id'] as String,
        farmerId: m['farmer_id'] as String,
        agentId: m['agent_id'] as String,
        price: _int(m['price_per_40kg'])!,
        quantityKg: _dbl(m['quantity_kg'])!,
        status: m['status'] as String,
        windowEndsAt: _dt(m['window_ends_at'])!,
        farmerConfirmed: m['farmer_confirmed'] == true,
        agentConfirmed: m['agent_confirmed'] == true,
        reportReason: m['report_reason'] as String?,
        createdAt: _dt(m['created_at'])!,
      );
}

class AppNotification {
  AppNotification({required this.id, required this.kind, required this.data, required this.createdAt, this.readAt});
  final int id;
  final String kind;
  final Map<String, dynamic> data;
  final DateTime createdAt;
  final DateTime? readAt;

  factory AppNotification.fromMap(Map<String, dynamic> m) => AppNotification(
        id: _int(m['id'])!,
        kind: m['kind'] as String,
        data: Map<String, dynamic>.from((m['data'] as Map?) ?? const {}),
        createdAt: _dt(m['created_at'])!,
        readAt: _dt(m['read_at']),
      );
}

class MarketRate {
  MarketRate(this.market, this.low, this.high, this.date, this.daysOld);
  final String market;
  final int low;
  final int high;
  final DateTime date;
  final int daysOld;

  factory MarketRate.fromMap(Map<String, dynamic> m) => MarketRate((m['market'] as String?) ?? 'Okara',
      _int(m['rate_low'])!, _int(m['rate_high'])!, DateTime.parse(m['rate_date'] as String), _int(m['days_old']) ?? 0);
}

/// Reply of POST /listings/{id}/grade (DIR-03).
class GradingResult {
  GradingResult(this.raw);
  final Map<String, dynamic> raw;

  String get grade => raw['grade'] as String;
  double get qualityScore => _dbl(raw['quality_score'])!;
  GradeFlags get flags => GradeFlags.fromMap(raw['flags']);
  String get modelVersion => raw['model_version'] as String;
  List<Map<String, dynamic>> get samples =>
      ((raw['sample_results'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  List<String> get notes => ((raw['notes'] as List?) ?? const []).whereType<String>().toList();
}

/// Reply of POST /listings/{id}/price, also stored as price_estimates.result.
class PriceEstimate {
  PriceEstimate(this.raw);
  final Map<String, dynamic> raw;

  bool get available => raw['available'] != false;
  int? get low => _int(raw['price_low']);
  int? get high => _int(raw['price_high']);
  bool get isStale => raw['is_stale'] == true;
  bool get uncertain => raw['uncertain'] == true;
  String get market => (raw['market'] as String?) ?? 'Okara';
  String? get modelVersion => raw['model_version'] as String?;
  List<String> get gradesInRange => ((raw['grades_in_range'] as List?) ?? const []).cast<String>();
  List<Map<String, dynamic>> get factors =>
      ((raw['factors'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  List<String> get noteKeys => ((raw['note_keys'] as List?) ?? const []).cast<String>();
  Map<String, dynamic>? get outlook => raw['outlook'] == null ? null : Map<String, dynamic>.from(raw['outlook'] as Map);

  /// The grading API's notes (required disclaimers), saved with the estimate.
  List<String> get notes => ((raw['notes'] as List?) ?? const []).whereType<String>().toList();
}
