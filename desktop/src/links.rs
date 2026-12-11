//! Where to send money to the author. One list, one place: add a coin here and it appears on the Support page with a
//! copy button and a QR code. (Addresses are only ever shown on screen — the app never contacts anything with them.)

pub struct Donation {
    /// "Bitcoin", "USDT", "TON"…
    pub coin: &'static str,
    /// "Bitcoin network", "TRC-20", …
    pub network: &'static str,
    /// Empty = not published yet (the coin is listed as "coming soon").
    pub address: &'static str,
    /// Shown first with a "recommended" badge.
    pub recommended: bool,
}

/// Crypto only, same list as the phone (app/.../Links.kt). Monero is recommended: private by design.
pub const DONATIONS: &[Donation] = &[
    Donation { coin: "Monero (XMR)", network: "Monero", address: "89DRpjfQeyjSxpsKYsd2dwJwjCjqLRjsrEf3kWcjKYyM5BRykkY2qiqEoJmPZrCpLR3J7jqLFUrgdEbYzF7ELLk28oYcQvS", recommended: true },
    Donation { coin: "Bitcoin (BTC)", network: "Bitcoin", address: "bc1qknsaqeupv2z9v24m7mvh0zxutewq32lqr7l2cv", recommended: false },
    Donation { coin: "Tether (USDT)", network: "Arbitrum One", address: "0x2E6568ec773f220e7ED672Bd54AaF8Bd20f24c81", recommended: false },
];

/// The coin's own logo (Monero, Bitcoin, Tether), drawn as a small SVG next to its name.
pub fn coin_svg(coin: &str) -> &'static str {
    if coin.starts_with("Monero") { XMR } else if coin.starts_with("Bitcoin") { BTC } else if coin.starts_with("Tether") { USDT } else { "" }
}
const XMR: &str = r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="11.6" fill="#fff"/><path fill="#F26822" d="M12 0C5.365 0 0 5.373 0 12.015c0 1.335.228 2.607.618 3.81h3.577V5.729L12 13.545l7.805-7.815v10.095h3.577c.389-1.203.618-2.475.618-3.81C24 5.375 18.635 0 12 0z"/><path fill="#4D4D4D" d="M10.212 15.307l-3.417-3.421v6.351H1.758C3.87 21.689 7.678 24 12 24s8.162-2.311 10.245-5.764h-5.04v-6.351l-3.386 3.421-1.788 1.79-1.814-1.79h-.005z"/></svg>"##;
const BTC: &str = r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="11" fill="#fff"/><path fill="#F7931A" d="M23.638 14.904c-1.602 6.43-8.113 10.34-14.542 8.736C2.67 22.05-1.244 15.525.362 9.105 1.962 2.67 8.475-1.243 14.9.358c6.43 1.605 10.342 8.115 8.738 14.548v-.002zm-6.35-4.613c.24-1.59-.974-2.45-2.64-3.03l.54-2.153-1.315-.33-.525 2.107c-.345-.087-.705-.167-1.064-.25l.526-2.127-1.32-.33-.54 2.165c-.285-.067-.565-.132-.84-.2l-1.815-.45-.35 1.407s.975.225.955.236c.535.136.63.486.615.766l-1.477 5.92c-.075.18-.24.45-.614.35.015.02-.96-.24-.96-.24l-.66 1.51 1.71.426.93.242-.54 2.19 1.32.327.54-2.17c.36.1.705.19 1.05.273l-.51 2.154 1.32.33.545-2.19c2.24.427 3.93.257 4.64-1.774.57-1.637-.03-2.58-1.217-3.196.854-.193 1.5-.76 1.68-1.93h.01zm-3.01 4.22c-.404 1.64-3.157.75-4.05.53l.72-2.9c.896.23 3.757.67 3.33 2.37zm.41-4.24c-.37 1.49-2.662.735-3.405.55l.654-2.64c.744.18 3.137.524 2.75 2.084v.006z"/></svg>"##;
const USDT: &str = r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="12" fill="#26A17B"/><path fill="#fff" d="M6.4 5.9h11.2v2.75h-4.2v1.62c2.62.14 4.55.66 4.55 1.28s-1.93 1.14-4.55 1.28v5.67h-2.8v-5.67c-2.62-.14-4.55-.66-4.55-1.28s1.93-1.14 4.55-1.28V8.65H6.4zm4.2 4.95c-1.9.12-3.25.43-3.25.67 0 .3 2.08.68 4.65.68s4.65-.38 4.65-.68c0-.24-1.35-.55-3.25-.67v1.5a24 24 0 0 1-2.8 0z"/></svg>"##;
