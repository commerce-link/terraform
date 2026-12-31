"""Creates sign-in accounts in the shared user pool for CommerceLink Transfer, which has no rights to the pool."""
import json
import os
import re
import secrets
import string

import boto3
from botocore.exceptions import ClientError

cognito = boto3.client("cognito-idp")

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
    if not EMAIL_FORMAT.fullmatch(email):
        return {"status": "INVALID_EMAIL"}
    if not isinstance(password, str) or not password:
        return {"status": "WEAK_PASSWORD"}
    account = {"UserPoolId": os.environ["USER_POOL_ID"], "Username": email}
    store_id = _store_number()
    try:
        _create(account, store_id)
    except cognito.exceptions.InvalidParameterException:
        return {"status": "INVALID_EMAIL"}
    except cognito.exceptions.UsernameExistsException:
        if not _is_abandoned(account):
            return {"status": "EMAIL_EXISTS"}
        cognito.admin_delete_user(**account)
        _create(account, store_id)
    return _set_password(account, password, store_id)


def _create(account, store_id):
    email = account["Username"]
    attributes = {"email": email, "email_verified": "false", "name": email,
                  "custom:role": "ADMIN", "custom:storeId": store_id}
    cognito.admin_create_user(**account, MessageAction="SUPPRESS", UserAttributes=[
        {"Name": name, "Value": value} for name, value in attributes.items()])


def _is_abandoned(account):
    """A registration whose address was never confirmed; invited users have another status."""
    user = cognito.admin_get_user(**account)
    attributes = {attribute["Name"]: attribute["Value"] for attribute in user["UserAttributes"]}
    return user["UserStatus"] == "CONFIRMED" and attributes.get("email_verified") == "false"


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
