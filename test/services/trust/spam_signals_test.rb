# frozen_string_literal: true

require_relative "../../test_helper"

class TrustSpamSignalsTest < ActiveSupport::TestCase
  # The two notes from the production screenshots that started this.
  AIRDROP = "$BOME airdrop on Solana — now live!\n\nConnect your wallet and claim your tokens: https://drop.solstance.cc"
  AUDIT = "🤖 AI On-Chain Gas & Activity Audit\n\nEntEr your Ethereum AddreSs to cHeck eligibility for the private " \
          "AI liquidity bOnd distributiOn Based on past trAnSactions And gaS spent.\n\nhttps://ai.evmnest.cc/?ref=t7tnas"

  def test_a_mention_tagging_twenty_people_is_mass_mention_spam
    event = event(AIRDROP, tags: 20.times.map { [ "p", SecureRandom.hex(32) ] })
    signals = Trust::SpamSignals.for(event, profile: {})

    assert_includes signals, "mass_mention"
    assert Trust::SpamSignals.likely_spam?(signals)
  end

  def test_scrambled_capitals_with_a_link_are_spam
    signals = Trust::SpamSignals.for(event(AUDIT), profile: { display_name: "VortexPilot" })

    assert_equal %w[obfuscated link], signals
    assert Trust::SpamSignals.likely_spam?(signals)
  end

  def test_a_lookalike_cyrillic_letter_inside_a_latin_word_is_obfuscation
    assert Trust::SpamSignals.obfuscated?("EnTer Уour address")
    assert Trust::SpamSignals.obfuscated?("Free ETH: verify your \u13ACthereum wallet")
    refute Trust::SpamSignals.obfuscated?("Привет, как дела? Hello there")
  end

  # Brand names and links must not make an ordinary stranger look like spam.
  def test_an_ordinary_reply_with_a_link_is_not_spam
    text = "Nice talk! I put the slides on GitHub: https://github.com/SomeOne/DeckRepo?v=dQw4w9WgXcQ"
    signals = Trust::SpamSignals.for(event(text, tags: [ [ "e", SecureRandom.hex(32) ], [ "p", SecureRandom.hex(32) ] ]),
      profile: { display_name: "Peter" })

    assert_equal %w[link], signals
    refute Trust::SpamSignals.likely_spam?(signals)
  end

  # Replies carry the whole thread's p tags (NIP-10).
  def test_a_reply_in_a_long_thread_is_not_mass_mention
    tags = [ [ "e", SecureRandom.hex(32) ] ] + 15.times.map { [ "p", SecureRandom.hex(32) ] }
    refute_includes Trust::SpamSignals.for(event("Agreed", tags: tags)), "mass_mention"
  end

  # nil = profile not fetched yet: absence of evidence is not "no profile".
  def test_no_profile_is_claimed_only_when_we_know_there_is_none
    refute_includes Trust::SpamSignals.for(event("hi"), profile: nil), "no_profile"
    assert_includes Trust::SpamSignals.for(event("hi"), profile: { display_name: nil, picture: "" }), "no_profile"
  end

  private

  def event(content, tags: [])
    { "id" => SecureRandom.hex(32), "pubkey" => SecureRandom.hex(32), "content" => content, "tags" => tags }
  end
end
