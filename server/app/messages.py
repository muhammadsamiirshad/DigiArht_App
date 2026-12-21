"""Push notification texts in Urdu and English (NFR-05). Keys match notifications.kind in the database."""

TEXT = {
    "new_bid": {
        "en": ("New bid", "A commission agent bid Rs {amount} per 40 kg on your corn."),
        "ur": ("نئی بولی", "ایک کمیشن ایجنٹ نے آپ کی مکئی پر فی 40 کلو {amount} روپے کی بولی دی ہے۔"),
    },
    "outbid": {
        "en": ("You were outbid", "The highest bid is now Rs {amount} per 40 kg."),
        "ur": ("آپ کی بولی سے زیادہ بولی آ گئی", "اب سب سے زیادہ بولی فی 40 کلو {amount} روپے ہے۔"),
    },
    "bid_accepted": {
        "en": ("Bid accepted", "The farmer accepted your bid of Rs {amount}. Open the deal to see contact details."),
        "ur": ("بولی منظور", "کسان نے آپ کی {amount} روپے کی بولی منظور کر لی۔ رابطے کی تفصیل کے لیے سودا کھولیں۔"),
    },
    "listing_closed": {
        "en": ("Listing closed", "A listing you bid on is no longer open."),
        "ur": ("لسٹنگ بند", "جس لسٹنگ پر آپ نے بولی دی تھی وہ اب کھلی نہیں ہے۔"),
    },
    "deal_confirmed_by_other": {
        "en": ("Deal confirmed", "The other side confirmed the deal is done. Please confirm too."),
        "ur": ("سودا تصدیق شدہ", "دوسری طرف نے سودا مکمل ہونے کی تصدیق کر دی ہے۔ آپ بھی تصدیق کریں۔"),
    },
    "deal_completed": {
        "en": ("Deal completed", "Both sides confirmed. The deal is complete."),
        "ur": ("سودا مکمل", "دونوں طرف نے تصدیق کر دی۔ سودا مکمل ہو گیا۔"),
    },
    "penalty": {
        "en": ("Deal reported", "The farmer reported that the deal was not completed. Your rating went down and bidding is paused."),
        "ur": ("سودا رپورٹ ہوا", "کسان نے بتایا کہ سودا مکمل نہیں ہوا۔ آپ کی ریٹنگ کم ہوئی اور بولی عارضی طور پر بند ہے۔"),
    },
    "deal_started": {
        "en": ("Deal started", "You accepted a bid of Rs {amount}. Contact the agent and complete the deal in time."),
        "ur": ("سودا شروع", "آپ نے {amount} روپے کی بولی منظور کی۔ ایجنٹ سے رابطہ کریں اور وقت پر سودا مکمل کریں۔"),
    },
    "listing_reopened": {
        "en": ("Listing open again", "Your listing is open for bids again."),
        "ur": ("لسٹنگ دوبارہ کھل گئی", "آپ کی لسٹنگ پر دوبارہ بولی لگ سکتی ہے۔"),
    },
    "deal_expired": {
        "en": ("Deal time ended", "The time to complete the deal ended. The listing is open again."),
        "ur": ("سودے کا وقت ختم", "سودا مکمل کرنے کا وقت ختم ہو گیا۔ لسٹنگ دوبارہ کھل گئی ہے۔"),
    },
    "verification_approved": {
        "en": ("Account verified", "Your documents were approved. You can now place bids."),
        "ur": ("اکاؤنٹ کی تصدیق ہو گئی", "آپ کے کاغذات منظور ہو گئے۔ اب آپ بولی لگا سکتے ہیں۔"),
    },
    "verification_rejected": {
        "en": ("Documents not approved", "Please check the administrator's note in the app and send them again."),
        "ur": ("کاغذات منظور نہیں ہوئے", "براہ کرم ایپ میں وجہ دیکھیں اور دوبارہ بھیجیں۔"),
    },
}


def push_text(kind: str, data: dict, language: str) -> tuple[str, str]:
    lang = language if language in ("en", "ur") else "ur"
    title, body = TEXT.get(kind, {}).get(lang) or ("DigiArht", "")
    try:
        body = body.format(**{k: (f"{v:,}" if isinstance(v, int) else v) for k, v in (data or {}).items()})
    except (KeyError, IndexError, ValueError):
        pass
    return title, body
