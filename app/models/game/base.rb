# frozen_string_literal: true

# Contract for a game profile. Subclasses provide the game-specific data;
# everything here raises so a half-implemented profile fails loudly.
module Game
  class Base
    # Privileged access levels, ranked most to least. A check for one of these
    # admits that level and every level above it (a Governor passes a :member
    # check). Guest is deliberately NOT here: it's the "not yet a member" state,
    # so higher roles don't inherit it and a :guest check matches guests only.
    RANKED_LEVELS = %i[admin staff helper member].freeze

    # Reusable, cumulative Discord permission building blocks for #server_roles.
    def guest_permissions
      %i[read_messages send_messages connect speak use_voice_activity use_slash_commands
         request_to_speak use_public_threads use_private_threads send_messages_in_threads]
    end

    def member_permissions
      guest_permissions + %i[create_instant_invite add_reactions stream embed_links
                             attach_files read_message_history use_external_emoji use_embedded_activities]
    end

    def officer_permissions
      member_permissions + %i[move_members manage_nicknames manage_messages mute_members deafen_members]
    end

    def management_permissions
      officer_permissions + %i[priority_speaker kick_members ban_members manage_channels manage_roles]
    end

    def administrator_permissions
      %i[administrator]
    end

    # Human-readable game name, e.g. "New World"
    def display_name
      raise NotImplementedError, "#{self.class} must implement #display_name"
    end

    # The ranked server roles to create during setup, most privileged first:
    # array of { name:, colour:, permissions: }
    def hierarchy_roles
      raise NotImplementedError, "#{self.class} must implement #hierarchy_roles"
    end

    # Maps each access group to the game role names that satisfy it:
    # { admin: %w[Governor Consul], staff: %w[Officer], member: %w[Member], guest: %w[Guest] }
    # Groups may be omitted; a group may map to several roles.
    def access_roles
      raise NotImplementedError, "#{self.class} must implement #access_roles"
    end

    # Role names that satisfy an access check for `group`:
    #   :any                  -> every mapped role
    #   a ranked level        -> that level and every level above it
    #   anything else (guest) -> exactly that group's roles, no inheritance
    def role_names_for(group)
      return access_roles.values.flatten.uniq if group == :any

      groups =
        if RANKED_LEVELS.include?(group)
          RANKED_LEVELS[0..RANKED_LEVELS.index(group)]
        else
          [group]
        end

      groups.flat_map { |g| access_roles.fetch(g, []) }.uniq
    end

    # Game-specific server roles to create during setup (e.g. crafting roles).
    # Array of hashes: { name:, emoji:, colour: }
    def game_roles
      raise NotImplementedError, "#{self.class} must implement #game_roles"
    end

    # Weapon/class roles: array of { name:, emoji: }
    def weapons
      raise NotImplementedError, "#{self.class} must implement #weapons"
    end

    # Weapon choices for slash command options: { "Display" => "value" }
    def weapon_params
      raise NotImplementedError, "#{self.class} must implement #weapon_params"
    end

    # Reaction-role embeds: array of { title:, roles: [{ name:, emoji: }] }
    def react_role_groups
      raise NotImplementedError, "#{self.class} must implement #react_role_groups"
    end

    # Build registration fields as slash command choices: { "Display" => "value" }
    def heartrunes
      raise NotImplementedError, "#{self.class} must implement #heartrunes"
    end

    def armour_weights
      raise NotImplementedError, "#{self.class} must implement #armour_weights"
    end

    def builds
      raise NotImplementedError, "#{self.class} must implement #builds"
    end

    # Game server/world list for slash command choices: { "Display" => "value" }
    def servers
      raise NotImplementedError, "#{self.class} must implement #servers"
    end

    # Classes with a `#start` method to run as scheduled background tasks
    # (scrapers, cleanups). Return [] for games with no notifications.
    def notifiers
      []
    end
  end
end
