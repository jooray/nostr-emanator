import { application } from "./application"

import NostrLoginController from "./nostr_login_controller"
application.register("nostr-login", NostrLoginController)

import ThemeController from "./theme_controller"
application.register("theme", ThemeController)

import MarkdownEditorController from "./markdown_editor_controller"
application.register("markdown-editor", MarkdownEditorController)

import ContentBuilderController from "./content_builder_controller"
application.register("content-builder", ContentBuilderController)

import AccountPairingController from "./account_pairing_controller"
application.register("account-pairing", AccountPairingController)

import MediaPreviewController from "./media_preview_controller"
application.register("media-preview", MediaPreviewController)

import PostSchedulerController from "./post_scheduler_controller"
application.register("post-scheduler", PostSchedulerController)

import LocalTimeController from "./local_time_controller"
application.register("local-time", LocalTimeController)

import ClipboardController from "./clipboard_controller"
application.register("clipboard", ClipboardController)

import MobileNavController from "./mobile_nav_controller"
application.register("mobile-nav", MobileNavController)

import InlineReplyController from "./inline_reply_controller"
application.register("inline-reply", InlineReplyController)

import DisclosureController from "./disclosure_controller"
application.register("disclosure", DisclosureController)

import TrustAuthorController from "./trust_author_controller"
application.register("trust-author", TrustAuthorController)

import InteractionActionsController from "./interaction_actions_controller"
application.register("interaction-actions", InteractionActionsController)

import InteractionsFilterController from "./interactions_filter_controller"
application.register("interactions-filter", InteractionsFilterController)

import AccountPickerController from "./account_picker_controller"
application.register("account-picker", AccountPickerController)

import ExpandableController from "./expandable_controller"
application.register("expandable", ExpandableController)

import BlossomUploadController from "./blossom_upload_controller"
application.register("blossom-upload", BlossomUploadController)

import FlashController from "./flash_controller"
application.register("flash", FlashController)

import DmFilterController from "./dm_filter_controller"
application.register("dm-filter", DmFilterController)

import DmThreadController from "./dm_thread_controller"
application.register("dm-thread", DmThreadController)

import DmComposerController from "./dm_composer_controller"
application.register("dm-composer", DmComposerController)

import DmRecipientController from "./dm_recipient_controller"
application.register("dm-recipient", DmRecipientController)

import DmDeliveryController from "./dm_delivery_controller"
application.register("dm-delivery", DmDeliveryController)

import ProfileEditorController from "./profile_editor_controller"
application.register("profile-editor", ProfileEditorController)

import RepostPickerController from "./repost_picker_controller"
application.register("repost-picker", RepostPickerController)

import ElapsedController from "./elapsed_controller"
application.register("elapsed", ElapsedController)

import ProfileSettleController from "./profile_settle_controller"
application.register("profile-settle", ProfileSettleController)

import SigningPollController from "./signing_poll_controller"
application.register("signing-poll", SigningPollController)

import AndroidAppBannerController from "./android_app_banner_controller"
application.register("android-app-banner", AndroidAppBannerController)

import MentionController from "./mention_controller"
import ShareTextController from "./share_text_controller"
application.register("mention", MentionController)
application.register("share-text", ShareTextController)

import DropdownController from "./dropdown_controller"
application.register("dropdown", DropdownController)
