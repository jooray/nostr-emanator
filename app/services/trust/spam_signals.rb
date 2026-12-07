# frozen_string_literal: true

module Trust
  # Cheap content heuristics for notes from strangers. They never decide trust —
  # a spammer can dodge any of them — they only sort the Unknown section so the
  # obvious junk sinks to the bottom and is labelled.
  module SpamSignals
    # A note tagging this many people is a broadcast, not a conversation.
    MASS_MENTION = 10
    # Replies carry the p tags of everyone in the thread (NIP-10), so a reply in
    # a long thread legitimately tags many people; it needs far more.
    MASS_MENTION_IN_REPLY = 25
    # Words like "EntEr", "AddreSs", "bOnd": a lower-case letter followed by an
    # upper-case one. One or two happen in brand names (GitHub, PayPal); spam
    # that dodges keyword filters this way has many.
    MIXED_CASE_WORDS = 3
    LINK = %r{https?://}i

    module_function

    # profile: the cached kind-0 data, {} when the author has none, nil when we
    # simply have not fetched it yet (then "no_profile" is not claimed).
    def for(event, profile: nil)
      content = event["content"].to_s
      signals = []
      signals << "mass_mention" if mention_count(event) >= mass_mention_threshold(event)
      signals << "obfuscated" if obfuscated?(content)
      signals << "no_profile" if profile.is_a?(Hash) && profile.compact_blank.empty?
      signals << "link" if content.match?(LINK)
      signals
    end

    def likely_spam?(signals)
      signals.include?("mass_mention") ||
        (signals.include?("link") && (signals.include?("obfuscated") || signals.include?("no_profile"))) ||
        (signals.include?("obfuscated") && signals.include?("no_profile"))
    end

    def mass_mention_threshold(event)
      reply = (event["tags"] || []).any? { |tag| tag[0] == "e" }
      reply ? MASS_MENTION_IN_REPLY : MASS_MENTION
    end

    def mention_count(event)
      (event["tags"] || []).filter_map { |tag| tag[1] if tag[0] == "p" }.uniq.size
    end

    def obfuscated?(content)
      # URLs and nostr: references are mixed case by construction (video ids,
      # base64); only the prose counts.
      words = content.gsub(%r{(?:https?://|nostr:)\S+}i, " ").scan(/\p{L}+/)
      return true if words.any? { |word| homoglyph?(word) }

      words.count { |word| word.match?(/\p{Ll}\p{Lu}/) } >= MIXED_CASE_WORDS
    end

    # Latin mixed with Cyrillic, Greek or Cherokee inside one word ("Уour",
    # "Ꭼthereum"): a lookalike letter swapped in to slip past filters. Whole
    # Cyrillic or Greek words are fine — that is just another language.
    def homoglyph?(word)
      word.match?(/\p{Latin}/) && word.match?(/[\p{Cyrillic}\p{Greek}\p{Cherokee}]/)
    end
  end
end
