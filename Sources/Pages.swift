// Built-in pages: the start page and the "couldn't open" page.

import Foundation

enum Pages {
    /// Name of the script message the built-in pages send to open an address.
    static let openMessage = "pipOpen"

    static let start = page("""
      <h1>Put any page on top</h1>
      <form onsubmit="go(document.querySelector('input').value); return false">
        <input placeholder="Paste a link or search" aria-label="Address" autocomplete="off" spellcheck="false">
      </form>
      <nav>
        <button onclick="go('https://www.youtube.com')">YouTube</button>
        <button onclick="go('https://www.netflix.com')">Netflix</button>
        <button onclick="go('https://www.twitch.tv')">Twitch</button>
      </nav>
      """)

    static func failed(address: String, reason: String) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: [address]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "[\"\"]"
        // "<" is escaped so an address can't close the script element
        return page("""
          <h1>This page didn't open</h1>
          <p>\(escape(reason))</p>
          <nav><button onclick="go(address)">Try again</button></nav>
          <script>const [address] = \(json.replacingOccurrences(of: "<", with: "\\u003c"));</script>
          """)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    }

    private static func page(_ body: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><style>
          * { box-sizing: border-box; }
          body { margin: 0; height: 100vh; display: flex; align-items: center; justify-content: center;
                 background: linear-gradient(#262a5a, #121430); color: #fff; overflow: hidden;
                 font: 13px -apple-system, sans-serif; -webkit-user-select: none; cursor: default; }
          main { width: min(340px, 84vw); text-align: center; }
          h1 { font-size: 19px; font-weight: 650; letter-spacing: -.01em; margin: 0 0 14px; }
          p { margin: 0 0 14px; color: #c3c7ea; line-height: 1.45; }
          input { width: 100%; height: 36px; padding: 0 14px; border-radius: 10px; font: inherit; color: #fff;
                  border: 1px solid #ffffff2e; background: #ffffff14; outline: none; }
          input::placeholder { color: #aeb3dc; }
          input:focus { border-color: #6ec4ff; box-shadow: 0 0 0 3px #6ec4ff40; }
          nav { display: flex; gap: 8px; justify-content: center; margin-top: 12px; }
          button { height: 30px; padding: 0 14px; border: 0; border-radius: 15px; font: inherit; font-weight: 550;
                   color: #fff; background: #ffffff1f; }
          button:hover { background: #ffffff38; }
          button:focus-visible { outline: 2px solid #6ec4ff; outline-offset: 2px; }
        </style></head><body><main>\(body)</main>
        <script>const go = a => webkit.messageHandlers.\(openMessage).postMessage(a);</script>
        </body></html>
        """
    }
}
