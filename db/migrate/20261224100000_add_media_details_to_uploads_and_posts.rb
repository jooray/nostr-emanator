# Uploads used to be scratch rows; completed ones are now kept, because the
# NIP-92 imeta tag of a post is built from them when the post is signed, which
# may be weeks after the upload.
class AddMediaDetailsToUploadsAndPosts < ActiveRecord::Migration[8.1]
  def change
    change_table :blossom_uploads, bulk: true do |t|
      t.integer :width
      t.integer :height
      t.text :alt
      # Where the blob ended up: [{ "server" => "https://…", "url" => "https://…/<sha>.jpg" }]
      t.json :locations
      # Servers that refused it: [{ "server" => "https://…", "reason" => "…" }]
      t.json :skipped_servers
      t.boolean :metadata_removed
      t.index [ :user_id, :sha256 ]
    end

    # { "https://…/<sha>.jpg" => "what the picture shows" }
    add_column :posts, :media_alts, :json
  end
end
