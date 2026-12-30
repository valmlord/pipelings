from http import HTTPStatus
from typing import ClassVar


class SignInRefusedError(Exception):
    status: ClassVar[HTTPStatus]
    detail: ClassVar[str]


class AttemptInvalidError(SignInRefusedError):
    status = HTTPStatus.BAD_REQUEST
    detail = "This sign-in is no longer valid. Start again."


class SignInCancelledError(SignInRefusedError):
    status = HTTPStatus.FORBIDDEN
    detail = "The sign-in was cancelled on GitHub."


class SignInNotAcceptedError(SignInRefusedError):
    status = HTTPStatus.BAD_REQUEST
    detail = "GitHub did not accept this sign-in. Start again."


class NoUsableEmailError(SignInRefusedError):
    status = HTTPStatus.FORBIDDEN
    detail = (
        "GitHub did not give us a verified email address we can use. Set a verified primary "
        "email on GitHub, not its noreply address, allow access to it, and sign in again."
    )


class GitHubUnavailableError(SignInRefusedError):
    status = HTTPStatus.BAD_GATEWAY
    detail = "GitHub could not complete the sign-in. Try again in a few minutes."


class EmailTakenError(SignInRefusedError):
    status = HTTPStatus.CONFLICT
    detail = "This email address already belongs to another account."
