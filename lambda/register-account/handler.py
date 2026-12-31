"""Creates sign-in accounts in the shared user pool for CommerceLink Transfer, which has no rights to the pool."""
import json
import os
import re
import secrets
import string

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

# Short enough for a hung password call and then the rollback to end within the function's 15 s timeout.
cognito = boto3.client("cognito-idp", config=Config(
    connect_timeout=1, read_timeout=2, retries={"total_max_attempts": 2, "mode": "standard"}))

# The longest Cognito username; checked first, as the time to match EMAIL_FORMAT grows with the square of the length.
EMAIL_MAX_LENGTH = 128
EMAIL_FORMAT = re.compile(r"[^@\s]+@[^@\s]+\.[^@\s]+")


def handler(event, context):
    try:
        result = _register(event.get("email"), event.get("password"))
    except Exception as error:
        code = error.response["Error"]["Code"] if isinstance(error, ClientError) else type(error).__name__
        print(json.dumps({"result": "FAILED", "error": code}))
        # AWS error messages may quote the input, so the cause is not passed on.
        raise RuntimeError("Account registration failed") from None
    print(json.dumps({"result": result["status"], "storeId": result.get("storeId")}))
    return result


def _register(email, password):
    email = email.strip().lower() if isinstance(email, str) else ""
    if len(email) > EMAIL_MAX_LENGTH or not EMAIL_FORMAT.fullmatch(email):
        return {"status": "INVALID_EMAIL"}
    if not isinstance(password, str) or not password:
        return {"status": "WEAK_PASSWORD"}
    account = {"UserPoolId": os.environ["USER_POOL_ID"], "Username": email}
    store_id = _store_number()
    try:
        user_id = _create_replacing_abandoned(account, store_id)
    except cognito.exceptions.InvalidParameterException:
        return {"status": "INVALID_EMAIL"}
    if user_id is None:
        return {"status": "EMAIL_EXISTS"}
    # By id from here on: the e-mail may point at another call's account a moment later.
    return _set_password({**account, "Username": user_id}, password, store_id)


def _create_replacing_abandoned(account, store_id):
    """The id of the account made by this call, or None when the address belongs to someone else."""
    for may_replace in (True, False):
        try:
            return _create(account, store_id)
        except cognito.exceptions.UsernameExistsException:
            user = cognito.admin_get_user(**account)
            attributes = {attribute["Name"]: attribute["Value"] for attribute in user["UserAttributes"]}
            # Our own number: Cognito created the account, the response was lost and the retry found it.
            if attributes.get("custom:storeId") == store_id:
                return user["Username"]
            if not (may_replace and _is_abandoned(user, attributes, account["Username"])):
                return None
            cognito.admin_delete_user(**{**account, "Username": user["Username"]})
            # The deletion cannot be undone, and this is the only record of whose data the old number held.
            print(json.dumps({"replacedStoreId": attributes.get("custom:storeId")}))


def _create(account, store_id):
    email = account["Username"]
    attributes = {"email": email, "email_verified": "false", "name": email,
                  "custom:role": "ADMIN", "custom:storeId": store_id}
    response = cognito.admin_create_user(**account, MessageAction="SUPPRESS", UserAttributes=[
        {"Name": name, "Value": value} for name, value in attributes.items()])
    return response["User"]["Username"]


def _is_abandoned(user, attributes, email):
    """A self-registration whose address was never confirmed, so that nobody can have relied on the account.

    Each condition spares an account a public form must not delete: an invited one, one with a confirmed address, one
    of another role, one made by hand (only a self-registration has the e-mail as its name) and one an operator
    disabled. An invited user gets the CONFIRMED status at the first sign-in, so the status alone protects nobody.
    """
    return (user["UserStatus"] == "CONFIRMED"
            and attributes.get("email_verified") == "false"
            and attributes.get("custom:role") == "ADMIN"
            and attributes.get("name") == email
            and user.get("Enabled") is True)


def _set_password(account, password, store_id):
    try:
        cognito.admin_set_user_password(**account, Password=password, Permanent=True)
    except Exception as error:
        # An account without a password would block the address for good.
        cognito.admin_delete_user(**account)
        if isinstance(error, (cognito.exceptions.InvalidPasswordException,
                              cognito.exceptions.InvalidParameterException)):
            return {"status": "WEAK_PASSWORD"}
        raise
    return {"status": "CREATED", "storeId": store_id}


def _store_number():
    return "".join(secrets.choice(string.ascii_lowercase + string.digits) for _ in range(10))
