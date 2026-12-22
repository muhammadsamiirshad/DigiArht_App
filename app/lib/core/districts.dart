/// The districts of Pakistan, for the district picker (onboarding, settings) and for checking a stored name.
/// The database holds the same list (supabase/migrations/0012_districts.sql) and refuses any other name.
/// Source: Wikipedia "List of districts of Pakistan" (December 2026), with the newer districts included so that
/// nobody is locked out; [aliases] are older or everyday names a user may type (Nawabshah, DG Khan, ...).
class District {
  const District(this.name, this.urdu, this.province, [this.aliases = const []]);

  /// The name saved in the database (English).
  final String name;
  final String urdu;
  final String province;
  final List<String> aliases;

  /// The name in the user's language.
  String label(String languageCode) => languageCode == 'ur' ? urdu : name;
}

class Districts {
  Districts._();

  static const provinceUrdu = {
    'Punjab': 'پنجاب',
    'Sindh': 'سندھ',
    'Khyber Pakhtunkhwa': 'خیبر پختونخوا',
    'Balochistan': 'بلوچستان',
    'Islamabad': 'اسلام آباد',
    'Gilgit-Baltistan': 'گلگت بلتستان',
    'Azad Kashmir': 'آزاد کشمیر',
  };

  static const all = <District>[
    // Punjab (41)
    District('Attock', 'اٹک', 'Punjab', ['Campbellpur']),
    District('Bahawalnagar', 'بہاولنگر', 'Punjab'),
    District('Bahawalpur', 'بہاولپور', 'Punjab'),
    District('Bhakkar', 'بھکر', 'Punjab'),
    District('Chakwal', 'چکوال', 'Punjab'),
    District('Chiniot', 'چنیوٹ', 'Punjab'),
    District('Dera Ghazi Khan', 'ڈیرہ غازی خان', 'Punjab', ['DG Khan', 'D.G. Khan']),
    District('Faisalabad', 'فیصل آباد', 'Punjab', ['Lyallpur']),
    District('Gujranwala', 'گوجرانوالہ', 'Punjab'),
    District('Gujrat', 'گجرات', 'Punjab'),
    District('Hafizabad', 'حافظ آباد', 'Punjab'),
    District('Jhang', 'جھنگ', 'Punjab'),
    District('Jhelum', 'جہلم', 'Punjab'),
    District('Kasur', 'قصور', 'Punjab', ['Qasur']),
    District('Khanewal', 'خانیوال', 'Punjab'),
    District('Khushab', 'خوشاب', 'Punjab'),
    District('Kot Addu', 'کوٹ ادو', 'Punjab'),
    District('Lahore', 'لاہور', 'Punjab'),
    District('Layyah', 'لیہ', 'Punjab', ['Leiah']),
    District('Lodhran', 'لودھراں', 'Punjab'),
    District('Mandi Bahauddin', 'منڈی بہاؤالدین', 'Punjab', ['MB Din', 'M.B. Din']),
    District('Mianwali', 'میانوالی', 'Punjab'),
    District('Multan', 'ملتان', 'Punjab'),
    District('Murree', 'مری', 'Punjab'),
    District('Muzaffargarh', 'مظفر گڑھ', 'Punjab'),
    District('Nankana Sahib', 'ننکانہ صاحب', 'Punjab'),
    District('Narowal', 'نارووال', 'Punjab'),
    District('Okara', 'اوکاڑہ', 'Punjab'),
    District('Pakpattan', 'پاکپتن', 'Punjab'),
    District('Rahim Yar Khan', 'رحیم یار خان', 'Punjab', ['RY Khan', 'RYK']),
    District('Rajanpur', 'راجن پور', 'Punjab'),
    District('Rawalpindi', 'راولپنڈی', 'Punjab', ['Pindi']),
    District('Sahiwal', 'ساہیوال', 'Punjab', ['Montgomery']),
    District('Sargodha', 'سرگودھا', 'Punjab'),
    District('Sheikhupura', 'شیخوپورہ', 'Punjab', ['Shekhupura']),
    District('Sialkot', 'سیالکوٹ', 'Punjab'),
    District('Talagang', 'تلہ گنگ', 'Punjab'),
    District('Taunsa', 'تونسہ', 'Punjab', ['Taunsa Sharif']),
    District('Toba Tek Singh', 'ٹوبہ ٹیک سنگھ', 'Punjab', ['TT Singh', 'TTS']),
    District('Vehari', 'وہاڑی', 'Punjab'),
    District('Wazirabad', 'وزیر آباد', 'Punjab'),
    // Sindh (30)
    District('Badin', 'بدین', 'Sindh'),
    District('Dadu', 'دادو', 'Sindh'),
    District('Ghotki', 'گھوٹکی', 'Sindh'),
    District('Hyderabad', 'حیدرآباد', 'Sindh'),
    District('Jacobabad', 'جیکب آباد', 'Sindh'),
    District('Jamshoro', 'جامشورو', 'Sindh'),
    District('Karachi Central', 'کراچی وسطی', 'Sindh'),
    District('Karachi East', 'کراچی شرقی', 'Sindh'),
    District('Karachi South', 'کراچی جنوبی', 'Sindh'),
    District('Karachi West', 'کراچی غربی', 'Sindh'),
    District('Kashmore', 'کشمور', 'Sindh'),
    District('Keamari', 'کیماڑی', 'Sindh'),
    District('Khairpur', 'خیرپور', 'Sindh'),
    District('Korangi', 'کورنگی', 'Sindh'),
    District('Larkana', 'لاڑکانہ', 'Sindh'),
    District('Malir', 'ملیر', 'Sindh'),
    District('Matiari', 'مٹیاری', 'Sindh'),
    District('Mirpur Khas', 'میرپور خاص', 'Sindh', ['Mirpurkhas']),
    District('Naushahro Feroze', 'نوشہرو فیروز', 'Sindh'),
    District('Qambar Shahdadkot', 'قمبر شہدادکوٹ', 'Sindh', ['Kambar']),
    District('Sanghar', 'سانگھڑ', 'Sindh'),
    District('Shaheed Benazirabad', 'شہید بینظیر آباد', 'Sindh', ['Nawabshah']),
    District('Shikarpur', 'شکارپور', 'Sindh'),
    District('Sujawal', 'سجاول', 'Sindh'),
    District('Sukkur', 'سکھر', 'Sindh'),
    District('Tando Allahyar', 'ٹنڈو الہ یار', 'Sindh'),
    District('Tando Muhammad Khan', 'ٹنڈو محمد خان', 'Sindh'),
    District('Tharparkar', 'تھرپارکر', 'Sindh', ['Mithi']),
    District('Thatta', 'ٹھٹھہ', 'Sindh'),
    District('Umerkot', 'عمرکوٹ', 'Sindh'),
    // Khyber Pakhtunkhwa (40)
    District('Abbottabad', 'ایبٹ آباد', 'Khyber Pakhtunkhwa'),
    District('Allai', 'الائی', 'Khyber Pakhtunkhwa'),
    District('Bajaur', 'باجوڑ', 'Khyber Pakhtunkhwa'),
    District('Bannu', 'بنوں', 'Khyber Pakhtunkhwa'),
    District('Battagram', 'بٹگرام', 'Khyber Pakhtunkhwa'),
    District('Buner', 'بونیر', 'Khyber Pakhtunkhwa'),
    District('Central Dir', 'وسطی دیر', 'Khyber Pakhtunkhwa'),
    District('Charsadda', 'چارسدہ', 'Khyber Pakhtunkhwa'),
    District('Dera Ismail Khan', 'ڈیرہ اسماعیل خان', 'Khyber Pakhtunkhwa', ['DI Khan', 'D.I. Khan']),
    District('Hangu', 'ہنگو', 'Khyber Pakhtunkhwa'),
    District('Haripur', 'ہری پور', 'Khyber Pakhtunkhwa'),
    District('Karak', 'کرک', 'Khyber Pakhtunkhwa'),
    District('Khyber', 'خیبر', 'Khyber Pakhtunkhwa'),
    District('Kohat', 'کوہاٹ', 'Khyber Pakhtunkhwa'),
    District('Kolai Palas', 'کولائی پالس', 'Khyber Pakhtunkhwa'),
    District('Kurram', 'کرم', 'Khyber Pakhtunkhwa'),
    District('Lakki Marwat', 'لکی مروت', 'Khyber Pakhtunkhwa'),
    District('Lower Chitral', 'لوئر چترال', 'Khyber Pakhtunkhwa', ['Chitral']),
    District('Lower Dir', 'لوئر دیر', 'Khyber Pakhtunkhwa', ['Dir']),
    District('Lower Kohistan', 'لوئر کوہستان', 'Khyber Pakhtunkhwa', ['Kohistan']),
    District('Lower South Waziristan', 'لوئر جنوبی وزیرستان', 'Khyber Pakhtunkhwa', ['South Waziristan']),
    District('Malakand', 'مالاکنڈ', 'Khyber Pakhtunkhwa'),
    District('Mansehra', 'مانسہرہ', 'Khyber Pakhtunkhwa'),
    District('Mardan', 'مردان', 'Khyber Pakhtunkhwa'),
    District('Mohmand', 'مہمند', 'Khyber Pakhtunkhwa'),
    District('North Waziristan', 'شمالی وزیرستان', 'Khyber Pakhtunkhwa'),
    District('Nowshera', 'نوشہرہ', 'Khyber Pakhtunkhwa'),
    District('Orakzai', 'اورکزئی', 'Khyber Pakhtunkhwa'),
    District('Paharpur', 'پہاڑپور', 'Khyber Pakhtunkhwa'),
    District('Peshawar', 'پشاور', 'Khyber Pakhtunkhwa'),
    District('Shangla', 'شانگلہ', 'Khyber Pakhtunkhwa'),
    District('Swabi', 'صوابی', 'Khyber Pakhtunkhwa'),
    District('Swat', 'سوات', 'Khyber Pakhtunkhwa'),
    District('Tank', 'ٹانک', 'Khyber Pakhtunkhwa'),
    District('Torghar', 'تورغر', 'Khyber Pakhtunkhwa'),
    District('Upper Chitral', 'اپر چترال', 'Khyber Pakhtunkhwa'),
    District('Upper Dir', 'اپر دیر', 'Khyber Pakhtunkhwa'),
    District('Upper Kohistan', 'اپر کوہستان', 'Khyber Pakhtunkhwa'),
    District('Upper South Waziristan', 'اپر جنوبی وزیرستان', 'Khyber Pakhtunkhwa'),
    District('Upper Swat', 'اپر سوات', 'Khyber Pakhtunkhwa'),
    // Balochistan (36)
    District('Awaran', 'آواران', 'Balochistan'),
    District('Barkhan', 'بارکھان', 'Balochistan'),
    District('Chagai', 'چاغی', 'Balochistan'),
    District('Chaman', 'چمن', 'Balochistan'),
    District('Dera Bugti', 'ڈیرہ بگٹی', 'Balochistan'),
    District('Duki', 'دکی', 'Balochistan'),
    District('Gwadar', 'گوادر', 'Balochistan'),
    District('Harnai', 'ہرنائی', 'Balochistan'),
    District('Hub', 'حب', 'Balochistan'),
    District('Jafarabad', 'جعفرآباد', 'Balochistan'),
    District('Jhal Magsi', 'جھل مگسی', 'Balochistan'),
    District('Kachhi', 'کچھی', 'Balochistan', ['Bolan']),
    District('Kalat', 'قلات', 'Balochistan'),
    District('Kech', 'کیچ', 'Balochistan', ['Turbat']),
    District('Kharan', 'خاران', 'Balochistan'),
    District('Khuzdar', 'خضدار', 'Balochistan'),
    District('Kohlu', 'کوہلو', 'Balochistan'),
    District('Lasbela', 'لسبیلہ', 'Balochistan'),
    District('Loralai', 'لورالائی', 'Balochistan'),
    District('Mastung', 'مستونگ', 'Balochistan'),
    District('Musakhel', 'موسیٰ خیل', 'Balochistan'),
    District('Nasirabad', 'نصیرآباد', 'Balochistan'),
    District('Nushki', 'نوشکی', 'Balochistan'),
    District('Panjgur', 'پنجگور', 'Balochistan'),
    District('Pishin', 'پشین', 'Balochistan'),
    District('Qila Abdullah', 'قلعہ عبداللہ', 'Balochistan', ['Killa Abdullah']),
    District('Qila Saifullah', 'قلعہ سیف اللہ', 'Balochistan', ['Killa Saifullah', 'Qilla Saifullah']),
    District('Quetta', 'کوئٹہ', 'Balochistan'),
    District('Sherani', 'شیرانی', 'Balochistan'),
    District('Sibi', 'سبی', 'Balochistan'),
    District('Sohbatpur', 'صحبت پور', 'Balochistan'),
    District('Surab', 'سوراب', 'Balochistan'),
    District('Usta Muhammad', 'استا محمد', 'Balochistan'),
    District('Washuk', 'واشک', 'Balochistan'),
    District('Zhob', 'ژوب', 'Balochistan'),
    District('Ziarat', 'زیارت', 'Balochistan'),
    // Islamabad (1)
    District('Islamabad', 'اسلام آباد', 'Islamabad', ['ICT']),
    // Gilgit-Baltistan (14)
    District('Astore', 'استور', 'Gilgit-Baltistan'),
    District('Darel', 'داریل', 'Gilgit-Baltistan'),
    District('Diamer', 'دیامر', 'Gilgit-Baltistan', ['Chilas']),
    District('Ghanche', 'گانچھے', 'Gilgit-Baltistan'),
    District('Ghizer', 'غذر', 'Gilgit-Baltistan'),
    District('Gilgit', 'گلگت', 'Gilgit-Baltistan'),
    District('Gupis-Yasin', 'گوپس یاسین', 'Gilgit-Baltistan'),
    District('Hunza', 'ہنزہ', 'Gilgit-Baltistan'),
    District('Kharmang', 'کھرمنگ', 'Gilgit-Baltistan'),
    District('Nagar', 'نگر', 'Gilgit-Baltistan'),
    District('Roundu', 'روندو', 'Gilgit-Baltistan'),
    District('Shigar', 'شگر', 'Gilgit-Baltistan'),
    District('Skardu', 'سکردو', 'Gilgit-Baltistan'),
    District('Tangir', 'تانگیر', 'Gilgit-Baltistan'),
    // Azad Kashmir (10)
    District('Bagh', 'باغ', 'Azad Kashmir'),
    District('Bhimber', 'بھمبر', 'Azad Kashmir'),
    District('Hattian Bala', 'ہٹیاں بالا', 'Azad Kashmir'),
    District('Haveli', 'حویلی', 'Azad Kashmir'),
    District('Kotli', 'کوٹلی', 'Azad Kashmir'),
    District('Mirpur', 'میرپور', 'Azad Kashmir'),
    District('Muzaffarabad', 'مظفرآباد', 'Azad Kashmir'),
    District('Neelum', 'نیلم', 'Azad Kashmir'),
    District('Poonch', 'پونچھ', 'Azad Kashmir', ['Rawalakot']),
    District('Sudhanoti', 'سدھنوتی', 'Azad Kashmir'),
  ];

  static final Map<String, District> _byKey = {for (final d in all) _key(d.name): d};

  /// Letters and digits only, lower case: "D.G. Khan" -> "dgkhan", "ڈیرہ غازی خان" -> "ڈیرہغازیخان".
  static String _key(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

  /// The district with this exact name (any case or spacing), or null.
  static District? byName(String? name) => name == null ? null : _byKey[_key(name)];

  static bool isValid(String? name) => byName(name) != null;

  /// Districts matching what the user typed, best matches first:
  /// the name starts with it, then a word of the name (or an alias) starts with it, then the name contains it.
  static List<District> search(String query) {
    final q = _key(query);
    if (q.isEmpty) return all;
    final scored = <(int, District)>[];
    for (final d in all) {
      final names = [d.name, d.urdu, ...d.aliases];
      int? best;
      for (final n in names) {
        final k = _key(n);
        final words = n.toLowerCase().split(RegExp(r'[\s\-.]+')).map(_key);
        final s = k.startsWith(q)
            ? (n == d.name || n == d.urdu ? 0 : 1)
            : words.any((w) => w.startsWith(q))
                ? 1
                : q.length >= 3 && k.contains(q)     // inside a name only from 3 letters on
                    ? 2
                    : null;
        if (s != null && (best == null || s < best)) best = s;
      }
      if (best != null) scored.add((best, d));
    }
    scored.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.name.compareTo(b.$2.name));
    return [for (final s in scored) s.$2];
  }
}
