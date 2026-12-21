# frozen_string_literal: true

require "test_helper"

# Pins every Bech32 use in Nostr::KeyConverter to NIP-19 vectors, so a bech32 gem
# bump that changes encode/decode behaviour fails here.
class KeyConverterBech32Test < ActiveSupport::TestCase
  PUBKEY = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
  NPUB = "npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6"
  NPUB2 = "npub1sg6plzptd64u62a878hep2kev88swjh3tw00gjsfl8f237lmu63q0uf63m"
  PUBKEY2 = "82341f882b6eabcd2ba7f1ef90aad961cf074af15b9ef44a09f9d2a8fbfbe6a2"
  NPROFILE = "nprofile1qqsrhuxx8l9ex335q7he0f09aej04zpazpl0ne2cgukyawd24mayt8gpp4mhxue69uhhytnc9e3k7mgpz4mhxue69uhkg6nzv9ejuumpv34kytnrdaksjlyr9p"
  EVENT_ID = "b" * 64

  test "npub vectors encode and decode" do
    assert_equal NPUB, Nostr::KeyConverter.hex_to_npub(PUBKEY)
    assert_equal NPUB2, Nostr::KeyConverter.hex_to_npub(PUBKEY2)
    assert_equal PUBKEY, Nostr::KeyConverter.npub_to_hex(NPUB)
    assert_equal PUBKEY2, Nostr::KeyConverter.npub_to_hex(NPUB2)
    assert Nostr::KeyConverter.valid_npub?(NPUB)
  end

  test "npub with a broken checksum is rejected" do
    refute Nostr::KeyConverter.valid_npub?(NPUB.sub(/.\z/, "q"))
    assert_nil Nostr::KeyConverter.npub_to_hex(NPUB.sub(/.\z/, "q"))
  end

  test "note round trip" do
    note = Nostr::KeyConverter.hex_to_note(EVENT_ID)
    assert note.start_with?("note1")
    assert_equal EVENT_ID, Nostr::KeyConverter.note_to_hex(note)
  end

  test "nevent round trip with relays and author" do
    nevent = Nostr::KeyConverter.hex_to_nevent(EVENT_ID, relays: [ "wss://r.x.com", "wss://djbas.sadkb.com" ], author_pubkey: PUBKEY)
    assert nevent.start_with?("nevent1")
    decoded = Nostr::KeyConverter.nevent_to_hex(nevent)
    assert_equal EVENT_ID, decoded[:event_id]
    assert_equal [ "wss://r.x.com", "wss://djbas.sadkb.com" ], decoded[:relays]
    assert_equal PUBKEY, decoded[:author]
  end

  test "nprofile vector decodes" do
    decoded = Nostr::KeyConverter.nprofile_to_components(NPROFILE)
    assert_equal PUBKEY, decoded[:pubkey]
    assert_equal [ "wss://r.x.com", "wss://djbas.sadkb.com" ], decoded[:relays]
  end

  test "naddr decodes a hand-built TLV through the same bech32 path" do
    identifier = "my-article"
    tlv = [ 0, identifier.bytesize ] + identifier.bytes + [ 2, 32 ] + [ PUBKEY ].pack("H*").bytes + [ 3, 4 ] + [ 30023 ].pack("N").bytes
    naddr = ::Bech32.encode("naddr", Nostr::KeyConverter.send(:convert_bits, tlv, 8, 5), ::Bech32::Encoding::BECH32)
    decoded = Nostr::KeyConverter.naddr_to_components(naddr)
    assert_equal identifier, decoded[:identifier]
    assert_equal PUBKEY, decoded[:pubkey]
    assert_equal 30023, decoded[:kind]
  end
end
