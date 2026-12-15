import unittest
from unittest.mock import Mock, patch

from dx5_backend import DX5Backend


class VolumeKeyTests(unittest.TestCase):
    def make_backend(self, attenuation, step_flag, muted=False):
        backend = DX5Backend(mock=True)
        backend.mock = False
        backend.devstate = Mock()
        backend.devstate.read_settings.return_value = {
            9: attenuation, 10: int(muted), 32: step_flag,
        }
        backend._write_volume = Mock(side_effect=lambda volume: volume)
        return backend

    def test_each_direction_uses_current_device_step(self):
        for attenuation, step_flag, current, step in ((106, 0, -53, 0.5), (53, 1, -53, 1)):
            for direction, sign in (("up", 1), ("down", -1)):
                with self.subTest(direction=direction, step=step):
                    backend = self.make_backend(attenuation, step_flag)
                    target = current + sign * step
                    self.assertEqual(backend.step_volume(direction), (target, False))
                    backend._write_volume.assert_called_once_with(target)

    def test_step_never_writes_if_required_settings_are_missing(self):
        backend = self.make_backend(53, 1)
        backend.devstate.read_settings.side_effect = RuntimeError("DX5 II settings timeout")
        with self.assertRaisesRegex(RuntimeError, "settings timeout"):
            backend.step_volume("up")
        backend.devstate.read_settings.assert_called_once_with("dx5ii", required_fields=(9, 10, 32))
        backend._write_volume.assert_not_called()

    def test_volume_up_at_maximum_does_not_write(self):
        backend = self.make_backend(0, 0)
        self.assertEqual(backend.step_volume("up"), (0, False))
        backend._write_volume.assert_not_called()

    def test_volume_down_reaches_software_mute(self):
        backend = self.make_backend(197, 0)
        self.assertEqual(backend.step_volume("down"), (-99.0, True))
        backend._write_volume.assert_called_once_with(-99.0)

    def test_muted_device_keeps_its_volume(self):
        for attenuation, muted, volume in ((53, True, -53), (99, False, -99)):
            for direction in ("up", "down"):
                with self.subTest(volume=volume, direction=direction):
                    backend = self.make_backend(attenuation, 1, muted)
                    self.assertEqual(backend.step_volume(direction), (volume, True))
                    backend._write_volume.assert_not_called()

    def test_batch_uses_one_read_and_one_write(self):
        backend = self.make_backend(106, 0)
        self.assertEqual(backend.step_volume("down", "down", "up", "down"), (-54, False))
        backend.devstate.read_settings.assert_called_once()
        backend._write_volume.assert_called_once_with(-54)

    def test_reversal_at_maximum_keeps_order(self):
        backend = self.make_backend(0, 1)
        self.assertEqual(backend.step_volume("up", "down"), (-1, False))
        backend._write_volume.assert_called_once_with(-1)

    def test_batch_cannot_unmute_after_reaching_minimum(self):
        backend = self.make_backend(98, 1)
        self.assertEqual(backend.step_volume("down", "up"), (-99, True))
        backend._write_volume.assert_called_once_with(-99)

    def test_batch_rejects_more_than_four_presses(self):
        backend = self.make_backend(53, 1)
        with self.assertRaises(ValueError):
            backend.step_volume(*("up",) * 5)
        backend.devstate.read_settings.assert_not_called()
        backend._write_volume.assert_not_called()

    def test_all_custom_steps_in_both_directions(self):
        for amount in (0.5, 1, 2, 3, 4, 5):
            for direction, sign in (("up", 1), ("down", -1)):
                with self.subTest(amount=amount, direction=direction):
                    backend = self.make_backend(106, 0)
                    target = -53 + sign * amount
                    self.assertEqual(backend.step_volume(direction, db_per_tap=amount),
                                     (target, False))
                    backend._write_volume.assert_called_once_with(target)

    def test_half_decibel_setting_uses_one_db_on_one_db_device(self):
        backend = self.make_backend(53, 1)
        self.assertEqual(backend.step_volume("down", db_per_tap=0.5), (-54, False))

    def test_larger_steps_respect_limits_and_mute(self):
        for attenuation, muted, direction, expected in (
            (1, False, "up", (0, False)),
            (98, False, "down", (-99, True)),
            (53, True, "up", (-53, True)),
        ):
            with self.subTest(attenuation=attenuation):
                backend = self.make_backend(attenuation, 1, muted)
                self.assertEqual(backend.step_volume(direction, db_per_tap=5), expected)
                if muted:
                    backend._write_volume.assert_not_called()

    def test_large_upward_steps_cannot_be_batched(self):
        backend = self.make_backend(53, 1)
        with self.assertRaisesRegex(ValueError, "must be sent on its own"):
            backend.step_volume("up", "up", db_per_tap=5)
        backend._write_volume.assert_not_called()

    def test_custom_step_rejects_unsupported_size(self):
        backend = self.make_backend(53, 1)
        with self.assertRaisesRegex(ValueError, "unsupported dB per tap"):
            backend.step_volume("down", db_per_tap=1.5)
        backend._write_volume.assert_not_called()

    def test_invalid_direction_is_rejected_without_a_write(self):
        backend = self.make_backend(53, 1)
        with self.assertRaises(ValueError):
            backend.step_volume("left")
        backend._write_volume.assert_not_called()


class SettingsReadTests(unittest.TestCase):
    @staticmethod
    def report(devstate, field, value):
        report = bytearray(15)
        report[:2] = bytes([0x22, 0x33])
        report[4] = field
        report[5:7] = bytes(devstate.GET_SETTINGS)
        report[7:11] = value.to_bytes(4, "big")
        return report

    def test_shortcut_returns_as_soon_as_all_fields_arrive(self):
        import devstate

        handle = Mock()
        handle.read.side_effect = [self.report(devstate, field, value)
                                   for field, value in ((32, 1), (10, 0), (9, 53), (15, 2))]
        with patch.object(devstate, "open_checked", return_value=handle):
            self.assertEqual(devstate.read_settings(required_fields=(9, 10, 32)),
                             {32: 1, 10: 0, 9: 53})
        self.assertEqual(handle.read.call_count, 3)
        handle.close.assert_called_once()

    def test_shortcut_rejects_partial_reply_at_deadline(self):
        import devstate

        handle = Mock()
        handle.read.return_value = self.report(devstate, 9, 53)
        with patch.object(devstate, "open_checked", return_value=handle):
            with patch.object(devstate.time, "time", side_effect=[0, 0.1, 2.1]):
                with self.assertRaisesRegex(RuntimeError, "missing fields"):
                    devstate.read_settings(required_fields=(9, 10, 32))
        handle.close.assert_called_once()

    def test_general_read_keeps_collecting_settings_until_deadline(self):
        import devstate

        handle = Mock()
        handle.read.side_effect = [self.report(devstate, field, 0) for field in (9, 10, 32, 15)]
        with patch.object(devstate, "open_checked", return_value=handle):
            with patch.object(devstate.time, "time", side_effect=[0, 0.1, 0.2, 0.3, 0.4, 2.1]):
                self.assertEqual(devstate.read_settings(), {9: 0, 10: 0, 32: 0, 15: 0})
        handle.close.assert_called_once()


if __name__ == "__main__":
    unittest.main()
