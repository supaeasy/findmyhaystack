#![no_std]

pub struct Frame {
    pub address: [u8; 6], // HCI uses least significant byte first.
    pub data: [u8; 31],
    pub len: u8,
}

// Studio static tag, serialized as the Apple public X coordinate followed
// by Google's registered EID. Neither private key is required on the device.
pub fn dual_frame(identity: &[u8; 48], google: bool) -> Frame {
    let (apple, eid) = identity.split_at(28);
    let mut data = [0; 31];
    let (prefix, len) = if google {
        data[..8].copy_from_slice(&[2, 1, 6, 25, 0x16, 0xaa, 0xfe, 0x41]);
        data[8..28].copy_from_slice(eid);
        // Hashed flags at byte 28 remain zero.
        (&eid[14..], 29)
    } else {
        data[..6].copy_from_slice(&[30, 0xff, 0x4c, 0, 0x12, 0x19]);
        data[7..29].copy_from_slice(&apple[6..]);
        // Preserve the two bits overwritten by the static address marker.
        data[29] = apple[0] >> 6;
        (&apple[..6], 31)
    };
    let mut address = core::array::from_fn(|i| prefix[5 - i]);
    address[5] |= 0xc0;
    Frame { address, data, len }
}

pub fn frame(pico2: bool, second: bool, cycle: u16) -> Frame {
    let board = if pico2 { 2 } else { 1 };
    let slot = if second { b'B' } else { b'A' };
    // Flags, complete local name, then test-only manufacturer data (0xffff).
    let mut data = [0; 31];
    data[..5].copy_from_slice(&[2, 1, 6, 9, 9]);
    data[5..13].copy_from_slice(b"Pico1W-A");
    data[9] = b'0' + board;
    data[12] = slot;
    data[13..19].copy_from_slice(&[17, 0xff, 0xff, 0xff, board, slot]);
    data[19..21].copy_from_slice(&cycle.to_le_bytes());
    data[21..].copy_from_slice(b"radio-test");
    Frame {
        address: [slot, board, 0x54, 0x43, 0x50, 0xc2],
        len: 31,
        data,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn apple_preserves_all_key_bits() {
        let mut id = core::array::from_fn(|i| i as u8);
        for first in 0..=255 {
            id[0] = first;
            let f = dual_frame(&id, false);
            assert_eq!(f.len, 31);
            assert_eq!(f.address, [5, 4, 3, 2, 1, first | 0xc0]);
            assert_eq!(&f.data[..7], &[30, 255, 76, 0, 18, 25, 0]);
            assert_eq!(&f.data[7..29], &id[6..28]);
            assert_eq!(&f.data[29..], &[first >> 6, 0]);
        }
    }

    #[test]
    fn google_service_data_excludes_padding() {
        let id = core::array::from_fn(|i| i as u8);
        let f = dual_frame(&id, true);
        assert_eq!(f.address, [47, 46, 45, 44, 43, 0xea]);
        assert_eq!(f.len, 29);
        assert_eq!(&f.data[..8], &[2, 1, 6, 25, 22, 170, 254, 65]);
        assert_eq!(&f.data[8..28], &id[28..]);
        assert_eq!(f.data[28], 0);
    }
    #[test]
    fn unique_addresses_and_names() {
        let mut seen = std::vec::Vec::new();
        for board in [false, true] {
            for slot in [false, true] {
                let f = frame(board, slot, 0x1234);
                assert_eq!(f.address[5] >> 6, 3);
                assert!(!seen.contains(&f.address));
                seen.push(f.address);
                assert_eq!(f.data[9], if board { b'2' } else { b'1' });
                assert_eq!(f.data[12], if slot { b'B' } else { b'A' });
                assert_eq!(&f.data[19..21], &[0x34, 0x12]);
            }
        }
    }
    #[test]
    fn full_legacy_packet() {
        let f = frame(false, false, 0);
        let mut i = 0;
        for kind in [1, 9, 0xff] {
            assert_eq!(f.data[i + 1], kind);
            i += 1 + f.data[i] as usize;
        }
        assert_eq!(i, 31);
    }
}
#[cfg(test)]
extern crate std;
pub mod rolling;
