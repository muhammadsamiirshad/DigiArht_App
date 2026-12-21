"""
One error format for the whole API:  HTTP status + {"code": "SOME_CODE", "detail": {...}}.
The app turns each code into an Urdu or English message, so the server never sends user-facing text.
"""
from fastapi import HTTPException

STATUS = {
    # not found
    "LISTING_NOT_FOUND": 404, "BID_NOT_FOUND": 404, "DEAL_NOT_FOUND": 404, "USER_NOT_FOUND": 404,
    "PROFILE_NOT_FOUND": 404, "SUBMISSION_NOT_FOUND": 404,
    # not allowed (403, Appendix B)
    "NOT_AN_AGENT": 403, "NOT_A_FARMER": 403, "AGENT_NOT_VERIFIED": 403, "AGENT_PENALISED": 403,
    "ACCOUNT_SUSPENDED": 403, "NOT_ADMIN": 403, "FORBIDDEN": 403, "ROLE_NOT_ALLOWED": 403,
    # state / rule conflicts (409)
    "LISTING_NOT_DRAFT": 409, "ALREADY_GRADED": 409, "LISTING_NOT_ACTIVE": 409, "LISTING_NOT_GRADED": 409,
    "LISTING_LOCKED": 409, "BID_NOT_HIGHER": 409, "BID_BELOW_MINIMUM": 409, "BID_TOO_HIGH": 409,
    "DEAL_CLOSED": 409, "WINDOW_ENDED": 409, "ALREADY_CONFIRMED": 409, "AGENT_NOT_AVAILABLE": 409,
    "LISTING_NOT_WITHDRAWABLE": 409, "NOT_PENDING": 409, "CANNOT_SUSPEND_SELF": 409, "ALREADY_SUBMITTED": 409,
    "ALREADY_VERIFIED": 409, "NO_MARKET_DATA": 409, "APPEND_ONLY": 409,
    # input (422)
    "PHOTO_REJECTED": 422, "BAD_PHOTO": 422, "TOO_MANY_PHOTOS": 422, "TOO_FEW_PHOTOS": 422, "BAD_INPUT": 422,
    "BAD_RATE": 422, "CNIC_REQUIRED": 422, "BAD_DOCUMENT_PATH": 422,
    # auth / limits / service
    "UNAUTHENTICATED": 401, "RATE_LIMITED": 429, "MODELS_NOT_LOADED": 503, "STORAGE_FAILED": 502,
    "DATABASE_UNREACHABLE": 503,
}


class ApiError(HTTPException):
    def __init__(self, code: str, detail: dict | None = None, status: int | None = None):
        super().__init__(status_code=status or STATUS.get(code, 400), detail={"code": code, **(detail or {})})
        self.code = code


def from_db_message(message: str) -> ApiError | None:
    """Database functions raise their code as the error message (see _fail in 0002_functions.sql)."""
    code = (message or "").strip().split("\n")[0]
    if code in STATUS:
        return ApiError(code)
    return None
