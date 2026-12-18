//! Finding the iPhone on the Wi-Fi without Apple's device service (Linux, or when it isn't running): iPhones that
//! allow Wi-Fi connections announce "_apple-mobdev2._tcp" with their Wi-Fi address in the name.

use std::net::IpAddr;
use std::time::{Duration, Instant};

use mdns_sd::{ServiceDaemon, ServiceEvent};

const SERVICE: &str = "_apple-mobdev2._tcp.local.";

/// The iPhone's address, by its Wi-Fi hardware address (from the pairing record), if it answers in [wait].
pub async fn find(wifi_mac: &str, wait: Duration) -> Option<IpAddr> {
    let mac = wifi_mac.trim().to_lowercase();
    if mac.is_empty() {
        return None;
    }
    tokio::task::spawn_blocking(move || find_blocking(&mac, wait)).await.ok().flatten()
}

fn find_blocking(mac: &str, wait: Duration) -> Option<IpAddr> {
    let daemon = ServiceDaemon::new().ok()?;
    let rx = daemon.browse(SERVICE).ok()?;
    let end = Instant::now() + wait;
    let mut found = None;
    while found.is_none() {
        let left = end.saturating_duration_since(Instant::now());
        if left.is_zero() {
            break;
        }
        match rx.recv_timeout(left) {
            Ok(ServiceEvent::ServiceResolved(info)) => {
                if matches_mac(info.get_fullname(), mac) {
                    // IPv4 first: link-local IPv6 needs a scope this doesn't know.
                    let mut addrs: Vec<IpAddr> = info.get_addresses().iter().copied().collect();
                    addrs.sort_by_key(|a| !a.is_ipv4());
                    found = addrs.into_iter().next();
                }
            }
            Ok(_) => {}
            Err(_) => break,
        }
    }
    let _ = daemon.shutdown();
    found
}

/// The name is "aa:bb:cc:dd:ee:ff@fe80::…._apple-mobdev2._tcp.local.".
fn matches_mac(fullname: &str, mac: &str) -> bool {
    fullname.split('@').next().is_some_and(|m| m.trim().to_lowercase() == mac)
}

#[cfg(test)]
mod tests {
    #[test]
    fn reads_the_name() {
        assert!(super::matches_mac("AA:BB:cc:dd:ee:01@fe80::1._apple-mobdev2._tcp.local.", "aa:bb:cc:dd:ee:01"));
        assert!(!super::matches_mac("aa:bb:cc:dd:ee:02@fe80::1._apple-mobdev2._tcp.local.", "aa:bb:cc:dd:ee:01"));
    }
}
