use crate::{Frame, dual_frame};

// Header: Google phase at build (seconds), Apple period in seconds, number
// of Apple public keys, rolling Google flag. Followed by 28-byte keys and
// a sequence of 20-byte EIDs, starting with the current pairing window.
pub struct Schedule<'a> {
    phase: u32,
    period: u32,
    keys: &'a [u8],
    eids: &'a [u8],
    rolling: bool,
}

impl<'a> Schedule<'a> {
    pub fn parse(bytes: &'a [u8]) -> Option<Self> {
        let header = bytes.get(..10)?;
        let phase = u32::from_le_bytes(header[..4].try_into().ok()?);
        let period = u32::from_le_bytes(header[4..8].try_into().ok()?);
        let count = header[8] as usize;
        if phase >= 1024 || period == 0 || !(1..=50).contains(&count) || header[9] > 1 {
            return None;
        }
        let rolling = header[9] == 1;
        let (keys, eids) = bytes[10..].split_at_checked(count * 28)?;
        if eids.is_empty() || !eids.len().is_multiple_of(20) || (!rolling && eids.len() != 20) {
            return None;
        }
        Some(Self {
            phase,
            period,
            keys,
            eids,
            rolling,
        })
    }

    // Re-evaluate at every switch from elapsed time, never count BLE loop iterations.
    pub fn frame(&self, seconds: u32, google: bool) -> Option<Frame> {
        let mut identity = [0; 48];
        if google {
            let window = if self.rolling {
                seconds.checked_add(self.phase)? / 1024
            } else {
                0
            };
            let offset = window as usize * 20;
            identity[28..].copy_from_slice(self.eids.get(offset..offset + 20)?);
        } else {
            let index = (seconds / self.period) as usize % (self.keys.len() / 28);
            identity[..28].copy_from_slice(&self.keys[index * 28..index * 28 + 28]);
        }
        Some(dual_frame(&identity, google))
    }
}

pub fn checkpoint(seconds: u32) -> [u8; 8] {
    let mut record = [0; 8];
    record[..4].copy_from_slice(&seconds.to_le_bytes());
    record[4..].copy_from_slice(&(!seconds).to_le_bytes());
    record
}

pub fn restore(record: [u8; 8]) -> Option<u32> {
    let seconds = u32::from_le_bytes(record[..4].try_into().ok()?);
    (record == checkpoint(seconds)).then_some(seconds)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn independent_boundaries_and_expiry() {
        let mut b = [0; 106];
        b[..10].copy_from_slice(&[255, 3, 0, 0, 60, 0, 0, 0, 2, 1]);
        b[10..38].fill(1);
        b[38..66].fill(2);
        b[66..86].fill(3);
        b[86..].fill(4);
        let s = Schedule::parse(&b).unwrap();
        for (t, key) in [(0, 1), (59, 1), (60, 2), (119, 2), (120, 1)] {
            assert_eq!(s.frame(t, false).unwrap().address[0], key);
        }
        for (t, key) in [(0, 3), (1, 4), (1024, 4)] {
            assert_eq!(s.frame(t, true).unwrap().address[0], key);
        }
        assert!(s.frame(1025, true).is_none());
        assert!(s.frame(1025, false).is_some());
        assert!(Schedule::parse(&b[..105]).is_none());
        b[9] = 0;
        let mixed = Schedule::parse(&b[..86]).unwrap();
        assert_eq!(mixed.frame(500000, true).unwrap().address[0], 3);
    }

    #[test]
    fn reject_torn_flash_records() {
        assert_eq!(restore([255; 8]), None);
        let mut r = checkpoint(123456);
        assert_eq!(restore(r), Some(123456));
        r[3] ^= 1;
        assert_eq!(restore(r), None);
    }
}
