import io
import os
import unittest
from contextlib import redirect_stdout

os.environ.update(USER_POOL_ID="eu-central-1_test", AWS_DEFAULT_REGION="eu-central-1",
                  AWS_ACCESS_KEY_ID="test", AWS_SECRET_ACCESS_KEY="test")

from botocore.stub import Stubber

import handler

POOL = "eu-central-1_test"
EMAIL = "jan@example.com"
PASSWORD = "Haslo123!x"
NUMBER = "abc123def4"
ACCOUNT = {"UserPoolId": POOL, "Username": EMAIL}
OLD_ACCOUNT = {"UserPoolId": POOL, "Username": "sub-1"}
OWN_ACCOUNT = {"UserPoolId": POOL, "Username": "sub-2"}
CREATED_USER = {"User": {"Username": "sub-2"}}
NEW_ACCOUNT = {**ACCOUNT, "MessageAction": "SUPPRESS", "UserAttributes": [
    {"Name": "email", "Value": EMAIL}, {"Name": "email_verified", "Value": "false"},
    {"Name": "name", "Value": EMAIL}, {"Name": "custom:role", "Value": "ADMIN"},
    {"Name": "custom:storeId", "Value": NUMBER}]}
NEW_PASSWORD = {**OWN_ACCOUNT, "Password": PASSWORD, "Permanent": True}


class RegisterAccountTest(unittest.TestCase):

    def setUp(self):
        self.cognito = Stubber(handler.cognito)
        self.cognito.activate()
        self.addCleanup(self.cognito.deactivate)
        original = handler._store_number
        handler._store_number = lambda: NUMBER
        self.addCleanup(setattr, handler, "_store_number", original)

    def register(self, **event):
        self.log = io.StringIO()
        with redirect_stdout(self.log):
            return handler.handler({"email": EMAIL, "password": PASSWORD, **event}, None)

    def account_exists(self, status, user_id="sub-1", **attributes):
        self.cognito.add_client_error("admin_create_user", "UsernameExistsException", expected_params=NEW_ACCOUNT)
        self.cognito.add_response("admin_get_user", {"Username": user_id, "UserStatus": status, "UserAttributes": [
            {"Name": name, "Value": value} for name, value in attributes.items()]}, ACCOUNT)

    def account_is_created(self):
        self.cognito.add_response("admin_create_user", CREATED_USER, NEW_ACCOUNT)
        self.password_is_set()

    def password_is_set(self):
        self.cognito.add_response("admin_set_user_password", {}, NEW_PASSWORD)

    def test_creates_an_admin_account_with_a_store_number(self):
        self.account_is_created()
        self.assertEqual({"status": "CREATED", "storeId": NUMBER}, self.register())
        self.cognito.assert_no_pending_responses()

    def test_normalises_the_email_and_ignores_other_fields(self):
        self.account_is_created()
        result = self.register(email="  Jan@Example.COM ", role="SUPER_ADMIN", storeId="zzzzzzzzzz")
        self.assertEqual({"status": "CREATED", "storeId": NUMBER}, result)

    def test_leaves_every_account_that_is_not_an_abandoned_registration(self):
        for status, attributes in (("CONFIRMED", {"email_verified": "true"}), ("CONFIRMED", {}),
                                   ("FORCE_CHANGE_PASSWORD", {"email_verified": "false"}),
                                   ("FORCE_CHANGE_PASSWORD", {"custom:storeId": "other00000"})):
            with self.subTest(status=status, attributes=attributes):
                self.account_exists(status, **attributes)
                self.assertEqual({"status": "EMAIL_EXISTS"}, self.register())
                self.cognito.assert_no_pending_responses()

    def test_replaces_an_abandoned_registration(self):
        self.account_exists("CONFIRMED", email_verified="false")
        self.cognito.add_response("admin_delete_user", {}, OLD_ACCOUNT)
        self.account_is_created()
        self.assertEqual({"status": "CREATED", "storeId": NUMBER}, self.register())
        self.cognito.assert_no_pending_responses()

    def test_fails_when_another_call_removed_the_abandoned_registration_first(self):
        self.account_exists("CONFIRMED", email_verified="false")
        self.cognito.add_client_error("admin_delete_user", "UserNotFoundException", expected_params=OLD_ACCOUNT)
        with self.assertRaises(RuntimeError):
            self.register()
        self.cognito.assert_no_pending_responses()

    def test_leaves_the_account_another_call_created_during_the_replacement(self):
        self.account_exists("CONFIRMED", email_verified="false")
        self.cognito.add_response("admin_delete_user", {}, OLD_ACCOUNT)
        self.account_exists("CONFIRMED", "sub-3", email_verified="false")
        self.assertEqual({"status": "EMAIL_EXISTS"}, self.register())
        self.cognito.assert_no_pending_responses()

    def test_finishes_the_account_whose_creation_response_was_lost(self):
        self.account_exists("FORCE_CHANGE_PASSWORD", "sub-2", **{"custom:storeId": NUMBER})
        self.password_is_set()
        self.assertEqual({"status": "CREATED", "storeId": NUMBER}, self.register())
        self.cognito.assert_no_pending_responses()

    def test_finishes_the_replacement_whose_creation_response_was_lost(self):
        self.account_exists("CONFIRMED", email_verified="false")
        self.cognito.add_response("admin_delete_user", {}, OLD_ACCOUNT)
        self.account_exists("FORCE_CHANGE_PASSWORD", "sub-2", **{"custom:storeId": NUMBER})
        self.password_is_set()
        self.assertEqual({"status": "CREATED", "storeId": NUMBER}, self.register())
        self.cognito.assert_no_pending_responses()

    def test_refused_password_removes_the_new_account(self):
        for error in ("InvalidPasswordException", "InvalidParameterException"):
            with self.subTest(error=error):
                self.cognito.add_response("admin_create_user", CREATED_USER, NEW_ACCOUNT)
                self.cognito.add_client_error("admin_set_user_password", error, expected_params=NEW_PASSWORD)
                self.cognito.add_response("admin_delete_user", {}, OWN_ACCOUNT)
                self.assertEqual({"status": "WEAK_PASSWORD"}, self.register())
                self.cognito.assert_no_pending_responses()

    def test_failed_password_removes_the_new_account_and_fails(self):
        self.cognito.add_response("admin_create_user", CREATED_USER, NEW_ACCOUNT)
        self.cognito.add_client_error("admin_set_user_password", "InternalErrorException")
        self.cognito.add_response("admin_delete_user", {}, OWN_ACCOUNT)
        with self.assertRaises(RuntimeError):
            self.register()
        self.cognito.assert_no_pending_responses()

    def test_fails_when_the_new_account_cannot_be_removed(self):
        self.cognito.add_response("admin_create_user", CREATED_USER, NEW_ACCOUNT)
        self.cognito.add_client_error("admin_set_user_password", "InvalidPasswordException")
        self.cognito.add_client_error("admin_delete_user", "InternalErrorException", expected_params=OWN_ACCOUNT)
        with self.assertRaises(RuntimeError):
            self.register()

    def test_refuses_bad_input_without_asking_cognito(self):
        for email in ("", "jan", "jan@example", "a b@example.com", None, {"x": 1}):
            with self.subTest(email=email):
                self.assertEqual({"status": "INVALID_EMAIL"}, self.register(email=email))
        for password in ("", None, 12345678):
            with self.subTest(password=password):
                self.assertEqual({"status": "WEAK_PASSWORD"}, self.register(password=password))

    def test_email_refused_by_cognito_is_invalid(self):
        self.cognito.add_client_error("admin_create_user", "InvalidParameterException")
        self.assertEqual({"status": "INVALID_EMAIL"}, self.register())

    def test_logs_the_result_and_never_the_email_or_password(self):
        self.account_is_created()
        self.register()
        self.assertIn("CREATED", self.log.getvalue())
        self.assertIn(NUMBER, self.log.getvalue())
        self.cognito.add_client_error("admin_create_user", "InternalErrorException", f"{EMAIL} {PASSWORD}")
        with self.assertRaises(RuntimeError) as failure:
            self.register()
        self.assertIn("InternalErrorException", self.log.getvalue())
        self.assertTrue(failure.exception.__suppress_context__)
        for text in (self.log.getvalue(), str(failure.exception)):
            self.assertNotIn(EMAIL, text)
            self.assertNotIn(PASSWORD, text)


class ClientTimeoutTest(unittest.TestCase):

    def test_a_hung_password_call_and_its_rollback_fit_in_the_function_timeout(self):
        config = handler.cognito.meta.config
        attempts = config.retries["total_max_attempts"]
        longest_backoff = sum(2 ** retry for retry in range(attempts - 1))
        longest_call = attempts * (config.connect_timeout + config.read_timeout) + longest_backoff
        self.assertLess(2 * longest_call, 15)


class StoreNumberTest(unittest.TestCase):

    def test_has_the_format_of_the_apps_store_ids(self):
        self.assertRegex(handler._store_number(), r"^[a-z0-9]{10}$")


if __name__ == "__main__":
    unittest.main()
