import ssl
import unittest
from unittest.mock import Mock, patch
from core import nora_main as main


class MQTTLocal(unittest.TestCase):
    def test_require_tls_and_credentials(self):
        for tls, user, password in [(False, "test", "fixture"), (True, "", "fixture"), (True, "test", "")]:
            client = Mock()
            with patch.multiple(main.config, MQTT_TLS=tls, MQTT_USER=user, MQTT_PASSWORD=password):
                with self.assertRaises(RuntimeError):
                    main._connect_mqtt(client)
                client.connect.assert_not_called()

    def test_tls(self):
        client = Mock()
        with patch.multiple(main.config, MQTT_TLS=True, MQTT_USER="test", MQTT_PASSWORD="fixture"):
            client.tls_set_context.side_effect = ssl.SSLError()
            with self.assertRaises(ssl.SSLError):
                main._connect_mqtt(client)
            client.connect.assert_not_called()
            client.tls_set_context.side_effect = None
            main._connect_mqtt(client)
            context = client.tls_set_context.call_args.args[0]
            self.assertTrue(context.check_hostname)
            self.assertEqual(context.verify_mode, ssl.CERT_REQUIRED)
            client.connect.assert_called_once()
