
# import unittest

# from state_model import classify_delta, encode_state


# class TestStateModel(unittest.TestCase):

#     def test_positive_deltas(self):
#         self.assertEqual(classify_delta(1), 0)
#         self.assertEqual(classify_delta(3), 1)
#         self.assertEqual(classify_delta(6), 2)
#         self.assertEqual(classify_delta(7), 3)
#         self.assertEqual(classify_delta(8), 4)
#         self.assertEqual(classify_delta(12), 5)
#         self.assertEqual(classify_delta(63), 5)

#     def test_negative_deltas(self):
#         self.assertEqual(classify_delta(-1), 6)
#         self.assertEqual(classify_delta(-8), 6)
#         self.assertEqual(classify_delta(-9), 7)
#         self.assertEqual(classify_delta(-100), 7)

#     def test_invalid_deltas(self):
#         with self.assertRaises(ValueError):
#             classify_delta(0)

#         with self.assertRaises(ValueError):
#             classify_delta(64)

#     def test_state_encoding(self):
#         self.assertEqual(encode_state(0, 3, 4), 28)
#         self.assertEqual(encode_state(0, 0, 0), 0)
#         self.assertEqual(encode_state(3, 7, 7), 255)

#     def test_invalid_state_inputs(self):
#         with self.assertRaises(ValueError):
#             encode_state(4, 0, 0)

#         with self.assertRaises(ValueError):
#             encode_state(0, 8, 0)


# if __name__ == "__main__":
#     unittest.main()




import unittest

from state_model import classify_delta, encode_state


class TestStateModel(unittest.TestCase):

    def test_positive_deltas(self):
        self.assertEqual(classify_delta(1), 0)
        self.assertEqual(classify_delta(3), 1)
        self.assertEqual(classify_delta(6), 2)
        self.assertEqual(classify_delta(7), 3)
        self.assertEqual(classify_delta(8), 4)
        self.assertEqual(classify_delta(9), 5)
        self.assertEqual(classify_delta(63), 5)
        self.assertEqual(classify_delta(64), 5)
        self.assertEqual(classify_delta(200), 5)

    def test_negative_deltas(self):
        self.assertEqual(classify_delta(-1), 6)
        self.assertEqual(classify_delta(-8), 6)
        self.assertEqual(classify_delta(-9), 7)
        self.assertEqual(classify_delta(-100), 7)

    def test_zero_delta_is_invalid(self):
        with self.assertRaises(ValueError):
            classify_delta(0)

    def test_state_encoding(self):
        self.assertEqual(encode_state(0, 3, 4), 28)
        self.assertEqual(encode_state(0, 0, 0), 0)
        self.assertEqual(encode_state(3, 7, 7), 255)

    def test_invalid_state_inputs(self):
        with self.assertRaises(ValueError):
            encode_state(4, 0, 0)

        with self.assertRaises(ValueError):
            encode_state(0, 8, 0)

        with self.assertRaises(ValueError):
            encode_state(0, 0, 8)


if __name__ == "__main__":
    unittest.main()
