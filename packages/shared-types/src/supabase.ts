export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  graphql_public: {
    Tables: {
      [_ in never]: never
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      graphql: {
        Args: {
          extensions?: Json
          operationName?: string
          query?: string
          variables?: Json
        }
        Returns: Json
      }
    }
    Enums: {
      [_ in never]: never
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
  public: {
    Tables: {
      active_conversation: {
        Row: {
          active_at: string
          conversation_id: string
          player_id: string
        }
        Insert: {
          active_at?: string
          conversation_id: string
          player_id: string
        }
        Update: {
          active_at?: string
          conversation_id?: string
          player_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "active_conversation_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "conversation"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "active_conversation_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: true
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      admin: {
        Row: {
          assigned_at: string
          id: string
          notes: string | null
          permissions: Json | null
          role: Database["public"]["Enums"]["admin_role_enum"]
        }
        Insert: {
          assigned_at?: string
          id: string
          notes?: string | null
          permissions?: Json | null
          role: Database["public"]["Enums"]["admin_role_enum"]
        }
        Update: {
          assigned_at?: string
          id?: string
          notes?: string | null
          permissions?: Json | null
          role?: Database["public"]["Enums"]["admin_role_enum"]
        }
        Relationships: [
          {
            foreignKeyName: "admin_id_fkey"
            columns: ["id"]
            isOneToOne: true
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      admin_alert: {
        Row: {
          action_url: string | null
          alert_type: string
          created_at: string
          dismissed_at: string | null
          dismissed_by: string | null
          expires_at: string | null
          hidden_from: string | null
          id: string
          is_dismissed: boolean
          is_read: boolean
          message: string
          metadata: Json | null
          read_at: string | null
          read_by: string | null
          severity: string
          source_id: string | null
          source_type: string | null
          target_roles: string[] | null
          title: string
        }
        Insert: {
          action_url?: string | null
          alert_type: string
          created_at?: string
          dismissed_at?: string | null
          dismissed_by?: string | null
          expires_at?: string | null
          hidden_from?: string | null
          id?: string
          is_dismissed?: boolean
          is_read?: boolean
          message: string
          metadata?: Json | null
          read_at?: string | null
          read_by?: string | null
          severity?: string
          source_id?: string | null
          source_type?: string | null
          target_roles?: string[] | null
          title: string
        }
        Update: {
          action_url?: string | null
          alert_type?: string
          created_at?: string
          dismissed_at?: string | null
          dismissed_by?: string | null
          expires_at?: string | null
          hidden_from?: string | null
          id?: string
          is_dismissed?: boolean
          is_read?: boolean
          message?: string
          metadata?: Json | null
          read_at?: string | null
          read_by?: string | null
          severity?: string
          source_id?: string | null
          source_type?: string | null
          target_roles?: string[] | null
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "admin_alert_dismissed_by_fkey"
            columns: ["dismissed_by"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "admin_alert_read_by_fkey"
            columns: ["read_by"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
        ]
      }
      admin_alert_preference: {
        Row: {
          admin_id: string
          alert_type: string
          created_at: string
          email_enabled: boolean
          id: string
          in_app_enabled: boolean
          min_severity: string
          push_enabled: boolean
          updated_at: string
        }
        Insert: {
          admin_id: string
          alert_type: string
          created_at?: string
          email_enabled?: boolean
          id?: string
          in_app_enabled?: boolean
          min_severity?: string
          push_enabled?: boolean
          updated_at?: string
        }
        Update: {
          admin_id?: string
          alert_type?: string
          created_at?: string
          email_enabled?: boolean
          id?: string
          in_app_enabled?: boolean
          min_severity?: string
          push_enabled?: boolean
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "admin_alert_preference_admin_id_fkey"
            columns: ["admin_id"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
        ]
      }
      admin_audit_log: {
        Row: {
          action_type: Database["public"]["Enums"]["admin_action_type_enum"]
          admin_id: string | null
          created_at: string
          entity_id: string | null
          entity_name: string | null
          entity_type: Database["public"]["Enums"]["admin_entity_type_enum"]
          id: string
          ip_address: unknown
          metadata: Json | null
          new_data: Json | null
          old_data: Json | null
          severity: string
          user_agent: string | null
        }
        Insert: {
          action_type: Database["public"]["Enums"]["admin_action_type_enum"]
          admin_id?: string | null
          created_at?: string
          entity_id?: string | null
          entity_name?: string | null
          entity_type: Database["public"]["Enums"]["admin_entity_type_enum"]
          id?: string
          ip_address?: unknown
          metadata?: Json | null
          new_data?: Json | null
          old_data?: Json | null
          severity?: string
          user_agent?: string | null
        }
        Update: {
          action_type?: Database["public"]["Enums"]["admin_action_type_enum"]
          admin_id?: string | null
          created_at?: string
          entity_id?: string | null
          entity_name?: string | null
          entity_type?: Database["public"]["Enums"]["admin_entity_type_enum"]
          id?: string
          ip_address?: unknown
          metadata?: Json | null
          new_data?: Json | null
          old_data?: Json | null
          severity?: string
          user_agent?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "admin_audit_log_admin_id_fkey"
            columns: ["admin_id"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
        ]
      }
      admin_device: {
        Row: {
          admin_id: string
          created_at: string | null
          device_name: string | null
          id: string
          is_active: boolean | null
          last_active: string | null
          platform: string
          push_token: string
          updated_at: string | null
        }
        Insert: {
          admin_id: string
          created_at?: string | null
          device_name?: string | null
          id?: string
          is_active?: boolean | null
          last_active?: string | null
          platform: string
          push_token: string
          updated_at?: string | null
        }
        Update: {
          admin_id?: string
          created_at?: string | null
          device_name?: string | null
          id?: string
          is_active?: boolean | null
          last_active?: string | null
          platform?: string
          push_token?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "admin_device_admin_id_fkey"
            columns: ["admin_id"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
        ]
      }
      admin_settings: {
        Row: {
          created_at: string | null
          description: string | null
          id: string
          key: string
          updated_at: string | null
          updated_by: string | null
          value: Json
        }
        Insert: {
          created_at?: string | null
          description?: string | null
          id?: string
          key: string
          updated_at?: string | null
          updated_by?: string | null
          value: Json
        }
        Update: {
          created_at?: string | null
          description?: string | null
          id?: string
          key?: string
          updated_at?: string | null
          updated_by?: string | null
          value?: Json
        }
        Relationships: [
          {
            foreignKeyName: "admin_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      analytics_snapshot: {
        Row: {
          created_at: string
          id: string
          metric_metadata: Json | null
          metric_name: string
          metric_type: string
          metric_value: number
          snapshot_date: string
          sport_id: string | null
        }
        Insert: {
          created_at?: string
          id?: string
          metric_metadata?: Json | null
          metric_name: string
          metric_type: string
          metric_value?: number
          snapshot_date: string
          sport_id?: string | null
        }
        Update: {
          created_at?: string
          id?: string
          metric_metadata?: Json | null
          metric_name?: string
          metric_type?: string
          metric_value?: number
          snapshot_date?: string
          sport_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "analytics_snapshot_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      announcement_fanout_job: {
        Row: {
          attempts: number
          conversation_id: string
          created_at: string
          id: string
          last_error: string | null
          last_player_id: string | null
          message_id: string
          notified_count: number
          processed_at: string | null
          sender_id: string
          status: string
        }
        Insert: {
          attempts?: number
          conversation_id: string
          created_at?: string
          id?: string
          last_error?: string | null
          last_player_id?: string | null
          message_id: string
          notified_count?: number
          processed_at?: string | null
          sender_id: string
          status?: string
        }
        Update: {
          attempts?: number
          conversation_id?: string
          created_at?: string
          id?: string
          last_error?: string | null
          last_player_id?: string | null
          message_id?: string
          notified_count?: number
          processed_at?: string | null
          sender_id?: string
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "announcement_fanout_job_message_id_fkey"
            columns: ["message_id"]
            isOneToOne: true
            referencedRelation: "message"
            referencedColumns: ["id"]
          },
        ]
      }
      app_min_version: {
        Row: {
          min_supported_version: string
          platform: string
          recommended_version: string | null
          store_url: string
          updated_at: string
        }
        Insert: {
          min_supported_version: string
          platform: string
          recommended_version?: string | null
          store_url: string
          updated_at?: string
        }
        Update: {
          min_supported_version?: string
          platform?: string
          recommended_version?: string | null
          store_url?: string
          updated_at?: string
        }
        Relationships: []
      }
      availability_block: {
        Row: {
          block_date: string
          block_type: Database["public"]["Enums"]["availability_block_type_enum"]
          court_id: string | null
          created_at: string | null
          created_by: string | null
          end_time: string | null
          facility_id: string
          id: string
          reason: string | null
          start_time: string | null
          updated_at: string | null
        }
        Insert: {
          block_date: string
          block_type?: Database["public"]["Enums"]["availability_block_type_enum"]
          court_id?: string | null
          created_at?: string | null
          created_by?: string | null
          end_time?: string | null
          facility_id: string
          id?: string
          reason?: string | null
          start_time?: string | null
          updated_at?: string | null
        }
        Update: {
          block_date?: string
          block_type?: Database["public"]["Enums"]["availability_block_type_enum"]
          court_id?: string | null
          created_at?: string | null
          created_by?: string | null
          end_time?: string | null
          facility_id?: string
          id?: string
          reason?: string | null
          start_time?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "availability_block_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "availability_block_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "availability_block_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
        ]
      }
      beta_signup: {
        Row: {
          city: string
          created_at: string | null
          email: string
          full_name: string
          id: number
          ip_address: string | null
          location: string | null
          phone: string | null
          pickleball_level: string | null
          plays_pickleball: boolean
          plays_tennis: boolean
          tennis_level: string | null
        }
        Insert: {
          city: string
          created_at?: string | null
          email: string
          full_name: string
          id?: never
          ip_address?: string | null
          location?: string | null
          phone?: string | null
          pickleball_level?: string | null
          plays_pickleball?: boolean
          plays_tennis?: boolean
          tennis_level?: string | null
        }
        Update: {
          city?: string
          created_at?: string | null
          email?: string
          full_name?: string
          id?: never
          ip_address?: string | null
          location?: string | null
          phone?: string | null
          pickleball_level?: string | null
          plays_pickleball?: boolean
          plays_tennis?: boolean
          tennis_level?: string | null
        }
        Relationships: []
      }
      booking: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          booking_date: string
          booking_type: Database["public"]["Enums"]["booking_type_enum"]
          cancellation_reason: string | null
          cancelled_at: string | null
          cancelled_by: string | null
          court_id: string | null
          court_slot_id: string | null
          created_at: string | null
          created_by: string | null
          currency: string | null
          end_time: string
          id: string
          metadata: Json | null
          notes: string | null
          organization_id: string | null
          payment_method: Database["public"]["Enums"]["payment_method"] | null
          payment_status: Database["public"]["Enums"]["payment_status"] | null
          player_id: string | null
          price_cents: number | null
          refund_amount_cents: number | null
          refund_status: string | null
          requires_approval: boolean | null
          start_time: string
          status: Database["public"]["Enums"]["booking_status"] | null
          stripe_charge_id: string | null
          stripe_payment_intent_id: string | null
          total_price: number | null
          updated_at: string | null
        }
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          booking_date: string
          booking_type?: Database["public"]["Enums"]["booking_type_enum"]
          cancellation_reason?: string | null
          cancelled_at?: string | null
          cancelled_by?: string | null
          court_id?: string | null
          court_slot_id?: string | null
          created_at?: string | null
          created_by?: string | null
          currency?: string | null
          end_time: string
          id?: string
          metadata?: Json | null
          notes?: string | null
          organization_id?: string | null
          payment_method?: Database["public"]["Enums"]["payment_method"] | null
          payment_status?: Database["public"]["Enums"]["payment_status"] | null
          player_id?: string | null
          price_cents?: number | null
          refund_amount_cents?: number | null
          refund_status?: string | null
          requires_approval?: boolean | null
          start_time: string
          status?: Database["public"]["Enums"]["booking_status"] | null
          stripe_charge_id?: string | null
          stripe_payment_intent_id?: string | null
          total_price?: number | null
          updated_at?: string | null
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          booking_date?: string
          booking_type?: Database["public"]["Enums"]["booking_type_enum"]
          cancellation_reason?: string | null
          cancelled_at?: string | null
          cancelled_by?: string | null
          court_id?: string | null
          court_slot_id?: string | null
          created_at?: string | null
          created_by?: string | null
          currency?: string | null
          end_time?: string
          id?: string
          metadata?: Json | null
          notes?: string | null
          organization_id?: string | null
          payment_method?: Database["public"]["Enums"]["payment_method"] | null
          payment_status?: Database["public"]["Enums"]["payment_status"] | null
          player_id?: string | null
          price_cents?: number | null
          refund_amount_cents?: number | null
          refund_status?: string | null
          requires_approval?: boolean | null
          start_time?: string
          status?: Database["public"]["Enums"]["booking_status"] | null
          stripe_charge_id?: string | null
          stripe_payment_intent_id?: string | null
          total_price?: number | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "booking_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_cancelled_by_fkey"
            columns: ["cancelled_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_court_slot_id_fkey"
            columns: ["court_slot_id"]
            isOneToOne: false
            referencedRelation: "court_slot"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      cancellation_policy: {
        Row: {
          created_at: string | null
          free_cancellation_hours: number | null
          id: string
          no_refund_hours: number | null
          organization_id: string
          partial_refund_hours: number | null
          partial_refund_percent: number | null
          updated_at: string | null
        }
        Insert: {
          created_at?: string | null
          free_cancellation_hours?: number | null
          id?: string
          no_refund_hours?: number | null
          organization_id: string
          partial_refund_hours?: number | null
          partial_refund_percent?: number | null
          updated_at?: string | null
        }
        Update: {
          created_at?: string | null
          free_cancellation_hours?: number | null
          id?: string
          no_refund_hours?: number | null
          organization_id?: string
          partial_refund_hours?: number | null
          partial_refund_percent?: number | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "cancellation_policy_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: true
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
        ]
      }
      conversation: {
        Row: {
          conversation_type: Database["public"]["Enums"]["conversation_type"]
          created_at: string | null
          created_by: string
          id: string
          match_id: string | null
          picture_url: string | null
          session_match_id: string | null
          sport_id: string | null
          title: string | null
          tournament_id: string | null
          tournament_match_id: string | null
          tournament_pool_number: number | null
          updated_at: string | null
        }
        Insert: {
          conversation_type: Database["public"]["Enums"]["conversation_type"]
          created_at?: string | null
          created_by: string
          id?: string
          match_id?: string | null
          picture_url?: string | null
          session_match_id?: string | null
          sport_id?: string | null
          title?: string | null
          tournament_id?: string | null
          tournament_match_id?: string | null
          tournament_pool_number?: number | null
          updated_at?: string | null
        }
        Update: {
          conversation_type?: Database["public"]["Enums"]["conversation_type"]
          created_at?: string | null
          created_by?: string
          id?: string
          match_id?: string | null
          picture_url?: string | null
          session_match_id?: string | null
          sport_id?: string | null
          title?: string | null
          tournament_id?: string | null
          tournament_match_id?: string | null
          tournament_pool_number?: number | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "conversation_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "conversation_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "conversation_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "conversation_session_match_id_fkey"
            columns: ["session_match_id"]
            isOneToOne: false
            referencedRelation: "session_matches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "conversation_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "conversation_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "conversation_tournament_match_id_fkey"
            columns: ["tournament_match_id"]
            isOneToOne: false
            referencedRelation: "tournament_matches"
            referencedColumns: ["id"]
          },
        ]
      }
      conversation_participant: {
        Row: {
          archived_at: string | null
          conversation_id: string
          created_at: string | null
          id: string
          is_archived: boolean | null
          is_muted: boolean | null
          is_pinned: boolean | null
          joined_at: string | null
          last_read_at: string | null
          pinned_at: string | null
          player_id: string
          updated_at: string | null
        }
        Insert: {
          archived_at?: string | null
          conversation_id: string
          created_at?: string | null
          id?: string
          is_archived?: boolean | null
          is_muted?: boolean | null
          is_pinned?: boolean | null
          joined_at?: string | null
          last_read_at?: string | null
          pinned_at?: string | null
          player_id: string
          updated_at?: string | null
        }
        Update: {
          archived_at?: string | null
          conversation_id?: string
          created_at?: string | null
          id?: string
          is_archived?: boolean | null
          is_muted?: boolean | null
          is_pinned?: boolean | null
          joined_at?: string | null
          last_read_at?: string | null
          pinned_at?: string | null
          player_id?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "conversation_participant_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "conversation"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "conversation_participant_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      court: {
        Row: {
          attributes: Json | null
          availability_status: Database["public"]["Enums"]["availability_enum"]
          court_number: number | null
          created_at: string
          external_provider_id: string | null
          facility_id: string
          id: string
          indoor: boolean
          is_active: boolean
          lighting: boolean
          lines_marked_for_multiple_sports: boolean
          name: string | null
          notes: string | null
          surface_type: Database["public"]["Enums"]["surface_type_enum"] | null
          updated_at: string
        }
        Insert: {
          attributes?: Json | null
          availability_status?: Database["public"]["Enums"]["availability_enum"]
          court_number?: number | null
          created_at?: string
          external_provider_id?: string | null
          facility_id: string
          id?: string
          indoor?: boolean
          is_active?: boolean
          lighting?: boolean
          lines_marked_for_multiple_sports?: boolean
          name?: string | null
          notes?: string | null
          surface_type?: Database["public"]["Enums"]["surface_type_enum"] | null
          updated_at?: string
        }
        Update: {
          attributes?: Json | null
          availability_status?: Database["public"]["Enums"]["availability_enum"]
          court_number?: number | null
          created_at?: string
          external_provider_id?: string | null
          facility_id?: string
          id?: string
          indoor?: boolean
          is_active?: boolean
          lighting?: boolean
          lines_marked_for_multiple_sports?: boolean
          name?: string | null
          notes?: string | null
          surface_type?: Database["public"]["Enums"]["surface_type_enum"] | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "courts_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
        ]
      }
      court_one_time_availability: {
        Row: {
          availability_date: string
          court_id: string | null
          created_at: string | null
          created_by: string | null
          end_time: string
          facility_id: string
          id: string
          is_available: boolean
          price_cents: number | null
          reason: string | null
          slot_duration_minutes: number
          start_time: string
          updated_at: string | null
        }
        Insert: {
          availability_date: string
          court_id?: string | null
          created_at?: string | null
          created_by?: string | null
          end_time: string
          facility_id: string
          id?: string
          is_available?: boolean
          price_cents?: number | null
          reason?: string | null
          slot_duration_minutes?: number
          start_time: string
          updated_at?: string | null
        }
        Update: {
          availability_date?: string
          court_id?: string | null
          created_at?: string | null
          created_by?: string | null
          end_time?: string
          facility_id?: string
          id?: string
          is_available?: boolean
          price_cents?: number | null
          reason?: string | null
          slot_duration_minutes?: number
          start_time?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "court_one_time_availability_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "court_one_time_availability_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "court_one_time_availability_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
        ]
      }
      court_slot: {
        Row: {
          court_id: string | null
          created_at: string | null
          day_of_week: Database["public"]["Enums"]["day_of_week"]
          end_time: string
          facility_id: string | null
          id: string
          is_available: boolean | null
          name: string | null
          price: number | null
          price_cents: number | null
          priority: number | null
          slot_duration_minutes: number | null
          start_time: string
          updated_at: string | null
          valid_from: string | null
          valid_until: string | null
        }
        Insert: {
          court_id?: string | null
          created_at?: string | null
          day_of_week: Database["public"]["Enums"]["day_of_week"]
          end_time: string
          facility_id?: string | null
          id?: string
          is_available?: boolean | null
          name?: string | null
          price?: number | null
          price_cents?: number | null
          priority?: number | null
          slot_duration_minutes?: number | null
          start_time: string
          updated_at?: string | null
          valid_from?: string | null
          valid_until?: string | null
        }
        Update: {
          court_id?: string | null
          created_at?: string | null
          day_of_week?: Database["public"]["Enums"]["day_of_week"]
          end_time?: string
          facility_id?: string | null
          id?: string
          is_available?: boolean | null
          name?: string | null
          price?: number | null
          price_cents?: number | null
          priority?: number | null
          slot_duration_minutes?: number | null
          start_time?: string
          updated_at?: string | null
          valid_from?: string | null
          valid_until?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "court_slot_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "court_slot_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
        ]
      }
      court_sport: {
        Row: {
          court_id: string
          created_at: string
          id: string
          sport_id: string
          updated_at: string
        }
        Insert: {
          court_id: string
          created_at?: string
          id?: string
          sport_id: string
          updated_at?: string
        }
        Update: {
          court_id?: string
          created_at?: string
          id?: string
          sport_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "court_sport_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "court_sport_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      data_provider: {
        Row: {
          api_base_url: string
          api_config: Json | null
          booking_url_template: string | null
          created_at: string
          id: string
          is_active: boolean
          name: string
          provider_type: string
          served_sport_ids: string[] | null
          updated_at: string
        }
        Insert: {
          api_base_url: string
          api_config?: Json | null
          booking_url_template?: string | null
          created_at?: string
          id?: string
          is_active?: boolean
          name: string
          provider_type: string
          served_sport_ids?: string[] | null
          updated_at?: string
        }
        Update: {
          api_base_url?: string
          api_config?: Json | null
          booking_url_template?: string | null
          created_at?: string
          id?: string
          is_active?: boolean
          name?: string
          provider_type?: string
          served_sport_ids?: string[] | null
          updated_at?: string
        }
        Relationships: []
      }
      data_provider_facility_type: {
        Row: {
          created_at: string
          data_provider_id: string
          external_facility_type_id: string
          external_facility_type_name: string | null
          sport_id: string
        }
        Insert: {
          created_at?: string
          data_provider_id: string
          external_facility_type_id: string
          external_facility_type_name?: string | null
          sport_id: string
        }
        Update: {
          created_at?: string
          data_provider_id?: string
          external_facility_type_id?: string
          external_facility_type_name?: string | null
          sport_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "data_provider_facility_type_data_provider_id_fkey"
            columns: ["data_provider_id"]
            isOneToOne: false
            referencedRelation: "data_provider"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "data_provider_facility_type_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      delivery_attempt: {
        Row: {
          attempt_number: number
          channel: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at: string
          error_message: string | null
          id: string
          invitation_id: string | null
          notification_id: string | null
          provider_response: Json | null
          status: Database["public"]["Enums"]["delivery_status_enum"]
        }
        Insert: {
          attempt_number: number
          channel: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at?: string
          error_message?: string | null
          id?: string
          invitation_id?: string | null
          notification_id?: string | null
          provider_response?: Json | null
          status: Database["public"]["Enums"]["delivery_status_enum"]
        }
        Update: {
          attempt_number?: number
          channel?: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at?: string
          error_message?: string | null
          id?: string
          invitation_id?: string | null
          notification_id?: string | null
          provider_response?: Json | null
          status?: Database["public"]["Enums"]["delivery_status_enum"]
        }
        Relationships: [
          {
            foreignKeyName: "delivery_attempt_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "discovery_push_outcome"
            referencedColumns: ["notification_id"]
          },
          {
            foreignKeyName: "delivery_attempt_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notification"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "delivery_attempts_invitation_id_fkey"
            columns: ["invitation_id"]
            isOneToOne: false
            referencedRelation: "invitation"
            referencedColumns: ["id"]
          },
        ]
      }
      digest_event: {
        Row: {
          event_type: string
          id: number
          occurred_at: string
          payload: Json | null
          resend_id: string | null
          user_id: string | null
        }
        Insert: {
          event_type: string
          id?: number
          occurred_at: string
          payload?: Json | null
          resend_id?: string | null
          user_id?: string | null
        }
        Update: {
          event_type?: string
          id?: number
          occurred_at?: string
          payload?: Json | null
          resend_id?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "digest_event_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      digest_send_log: {
        Row: {
          feed_size: number
          id: number
          resend_id: string
          sent_at: string
          status: string
          user_id: string
        }
        Insert: {
          feed_size: number
          id?: number
          resend_id: string
          sent_at?: string
          status?: string
          user_id: string
        }
        Update: {
          feed_size?: number
          id?: number
          resend_id?: string
          sent_at?: string
          status?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "digest_send_log_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      donations: {
        Row: {
          amount_cents: number
          created_at: string
          currency: string
          donor_email: string | null
          donor_message: string | null
          donor_name: string | null
          id: string
          status: string
          stripe_payment_intent_id: string
          updated_at: string
        }
        Insert: {
          amount_cents: number
          created_at?: string
          currency?: string
          donor_email?: string | null
          donor_message?: string | null
          donor_name?: string | null
          id?: string
          status?: string
          stripe_payment_intent_id: string
          updated_at?: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          currency?: string
          donor_email?: string | null
          donor_message?: string | null
          donor_name?: string | null
          id?: string
          status?: string
          stripe_payment_intent_id?: string
          updated_at?: string
        }
        Relationships: []
      }
      email_broadcast: {
        Row: {
          audience: Json
          body: string
          completed_at: string | null
          created_at: string
          created_by: string | null
          cta_text: string | null
          cta_url: string | null
          failed_count: number
          id: string
          recipients_total: number
          sent_count: number
          status: string
          subject: string
        }
        Insert: {
          audience?: Json
          body: string
          completed_at?: string | null
          created_at?: string
          created_by?: string | null
          cta_text?: string | null
          cta_url?: string | null
          failed_count?: number
          id?: string
          recipients_total?: number
          sent_count?: number
          status?: string
          subject: string
        }
        Update: {
          audience?: Json
          body?: string
          completed_at?: string | null
          created_at?: string
          created_by?: string | null
          cta_text?: string | null
          cta_url?: string | null
          failed_count?: number
          id?: string
          recipients_total?: number
          sent_count?: number
          status?: string
          subject?: string
        }
        Relationships: [
          {
            foreignKeyName: "email_broadcast_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
        ]
      }
      email_broadcast_recipient: {
        Row: {
          broadcast_id: string
          clicked_at: string | null
          delivered_at: string | null
          email: string
          id: number
          opened_at: string | null
          resend_id: string | null
          sent_at: string
          status: string
          user_id: string | null
        }
        Insert: {
          broadcast_id: string
          clicked_at?: string | null
          delivered_at?: string | null
          email: string
          id?: number
          opened_at?: string | null
          resend_id?: string | null
          sent_at?: string
          status?: string
          user_id?: string | null
        }
        Update: {
          broadcast_id?: string
          clicked_at?: string | null
          delivered_at?: string | null
          email?: string
          id?: number
          opened_at?: string | null
          resend_id?: string | null
          sent_at?: string
          status?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "email_broadcast_recipient_broadcast_id_fkey"
            columns: ["broadcast_id"]
            isOneToOne: false
            referencedRelation: "email_broadcast"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "email_broadcast_recipient_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      facility: {
        Row: {
          address: string | null
          archived_at: string | null
          attributes: Json | null
          city: string | null
          country: Database["public"]["Enums"]["country_enum"] | null
          created_at: string
          data_provider_id: string | null
          description: string | null
          external_provider_id: string | null
          facility_type:
            | Database["public"]["Enums"]["facility_type_enum"]
            | null
          id: string
          is_active: boolean
          is_first_come_first_serve: boolean
          latitude: number | null
          location: unknown
          longitude: number | null
          market_id: string | null
          membership_required: boolean
          name: string
          organization_id: string
          postal_code: string | null
          reviewed_at: string | null
          slug: string
          timezone: string | null
          updated_at: string
        }
        Insert: {
          address?: string | null
          archived_at?: string | null
          attributes?: Json | null
          city?: string | null
          country?: Database["public"]["Enums"]["country_enum"] | null
          created_at?: string
          data_provider_id?: string | null
          description?: string | null
          external_provider_id?: string | null
          facility_type?:
            | Database["public"]["Enums"]["facility_type_enum"]
            | null
          id?: string
          is_active?: boolean
          is_first_come_first_serve?: boolean
          latitude?: number | null
          location?: unknown
          longitude?: number | null
          market_id?: string | null
          membership_required?: boolean
          name: string
          organization_id: string
          postal_code?: string | null
          reviewed_at?: string | null
          slug: string
          timezone?: string | null
          updated_at?: string
        }
        Update: {
          address?: string | null
          archived_at?: string | null
          attributes?: Json | null
          city?: string | null
          country?: Database["public"]["Enums"]["country_enum"] | null
          created_at?: string
          data_provider_id?: string | null
          description?: string | null
          external_provider_id?: string | null
          facility_type?:
            | Database["public"]["Enums"]["facility_type_enum"]
            | null
          id?: string
          is_active?: boolean
          is_first_come_first_serve?: boolean
          latitude?: number | null
          location?: unknown
          longitude?: number | null
          market_id?: string | null
          membership_required?: boolean
          name?: string
          organization_id?: string
          postal_code?: string | null
          reviewed_at?: string | null
          slug?: string
          timezone?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "facility_data_provider_id_fkey"
            columns: ["data_provider_id"]
            isOneToOne: false
            referencedRelation: "data_provider"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "facility_market_id_fkey"
            columns: ["market_id"]
            isOneToOne: false
            referencedRelation: "market"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "facility_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_availability_snapshot: {
        Row: {
          booking_url: string | null
          court_name: string | null
          court_number: number | null
          currency: string | null
          external_court_id: string
          external_slot_id: string | null
          facility_id: string
          is_available: boolean
          price_cents: number | null
          refreshed_at: string
          slot_end: string
          slot_start: string
          source: string
          sport_id: string | null
        }
        Insert: {
          booking_url?: string | null
          court_name?: string | null
          court_number?: number | null
          currency?: string | null
          external_court_id: string
          external_slot_id?: string | null
          facility_id: string
          is_available: boolean
          price_cents?: number | null
          refreshed_at?: string
          slot_end: string
          slot_start: string
          source: string
          sport_id?: string | null
        }
        Update: {
          booking_url?: string | null
          court_name?: string | null
          court_number?: number | null
          currency?: string | null
          external_court_id?: string
          external_slot_id?: string | null
          facility_id?: string
          is_available?: boolean
          price_cents?: number | null
          refreshed_at?: string
          slot_end?: string
          slot_start?: string
          source?: string
          sport_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "facility_availability_snapshot_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "facility_availability_snapshot_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_contact: {
        Row: {
          attributes: Json | null
          contact_type: Database["public"]["Enums"]["facility_contact_type_enum"]
          created_at: string
          email: string | null
          facility_id: string
          id: string
          is_primary: boolean
          notes: string | null
          phone: string | null
          sport_id: string | null
          updated_at: string
          website: string | null
        }
        Insert: {
          attributes?: Json | null
          contact_type: Database["public"]["Enums"]["facility_contact_type_enum"]
          created_at?: string
          email?: string | null
          facility_id: string
          id?: string
          is_primary?: boolean
          notes?: string | null
          phone?: string | null
          sport_id?: string | null
          updated_at?: string
          website?: string | null
        }
        Update: {
          attributes?: Json | null
          contact_type?: Database["public"]["Enums"]["facility_contact_type_enum"]
          created_at?: string
          email?: string | null
          facility_id?: string
          id?: string
          is_primary?: boolean
          notes?: string | null
          phone?: string | null
          sport_id?: string | null
          updated_at?: string
          website?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "facility_contact_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "facility_contacts_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_contact_note: {
        Row: {
          contact_id: string
          notes: string
        }
        Insert: {
          contact_id: string
          notes: string
        }
        Update: {
          contact_id?: string
          notes?: string
        }
        Relationships: [
          {
            foreignKeyName: "facility_contact_note_contact_id_fkey"
            columns: ["contact_id"]
            isOneToOne: true
            referencedRelation: "facility_contact"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_file: {
        Row: {
          display_order: number | null
          facility_id: string
          file_id: string
          id: string
          is_primary: boolean | null
        }
        Insert: {
          display_order?: number | null
          facility_id: string
          file_id: string
          id?: string
          is_primary?: boolean | null
        }
        Update: {
          display_order?: number | null
          facility_id?: string
          file_id?: string
          id?: string
          is_primary?: boolean | null
        }
        Relationships: [
          {
            foreignKeyName: "facility_file_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "facility_file_file_id_fkey"
            columns: ["file_id"]
            isOneToOne: false
            referencedRelation: "file"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_image: {
        Row: {
          created_at: string
          description: string | null
          display_order: number
          facility_id: string
          file_size: number | null
          id: string
          is_primary: boolean
          metadata: Json | null
          mime_type: string | null
          storage_key: string
          thumbnail_url: string | null
          uploaded_at: string
          url: string
        }
        Insert: {
          created_at?: string
          description?: string | null
          display_order?: number
          facility_id: string
          file_size?: number | null
          id?: string
          is_primary?: boolean
          metadata?: Json | null
          mime_type?: string | null
          storage_key: string
          thumbnail_url?: string | null
          uploaded_at?: string
          url: string
        }
        Update: {
          created_at?: string
          description?: string | null
          display_order?: number
          facility_id?: string
          file_size?: number | null
          id?: string
          is_primary?: boolean
          metadata?: Json | null
          mime_type?: string | null
          storage_key?: string
          thumbnail_url?: string | null
          uploaded_at?: string
          url?: string
        }
        Relationships: [
          {
            foreignKeyName: "facility_image_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_refresh_lease: {
        Row: {
          acquired_at: string
          expires_at: string
          facility_id: string
        }
        Insert: {
          acquired_at: string
          expires_at: string
          facility_id: string
        }
        Update: {
          acquired_at?: string
          expires_at?: string
          facility_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "facility_refresh_lease_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: true
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_refresh_log: {
        Row: {
          consecutive_errors: number
          facility_id: string
          last_error: string | null
          refreshed_at: string
          source: string
        }
        Insert: {
          consecutive_errors?: number
          facility_id: string
          last_error?: string | null
          refreshed_at: string
          source: string
        }
        Update: {
          consecutive_errors?: number
          facility_id?: string
          last_error?: string | null
          refreshed_at?: string
          source?: string
        }
        Relationships: [
          {
            foreignKeyName: "facility_refresh_log_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: true
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_report: {
        Row: {
          admin_notes: string | null
          created_at: string
          description: string | null
          facility_id: string
          id: string
          priority: string | null
          reason: Database["public"]["Enums"]["facility_report_reason_enum"]
          reporter_id: string
          reviewed_at: string | null
          reviewed_by: string | null
          status: Database["public"]["Enums"]["report_status_enum"]
          suggested_value: Json | null
          updated_at: string
        }
        Insert: {
          admin_notes?: string | null
          created_at?: string
          description?: string | null
          facility_id: string
          id?: string
          priority?: string | null
          reason: Database["public"]["Enums"]["facility_report_reason_enum"]
          reporter_id: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["report_status_enum"]
          suggested_value?: Json | null
          updated_at?: string
        }
        Update: {
          admin_notes?: string | null
          created_at?: string
          description?: string | null
          facility_id?: string
          id?: string
          priority?: string | null
          reason?: Database["public"]["Enums"]["facility_report_reason_enum"]
          reporter_id?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["report_status_enum"]
          suggested_value?: Json | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "facility_report_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "facility_report_reporter_id_fkey"
            columns: ["reporter_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "facility_report_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
        ]
      }
      facility_sport: {
        Row: {
          created_at: string
          facility_id: string
          id: string
          sport_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          facility_id: string
          id?: string
          sport_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          facility_id?: string
          id?: string
          sport_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "facility_sport_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "facility_sport_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      feature_switch: {
        Row: {
          description: string
          enabled: boolean
          key: string
          updated_at: string
        }
        Insert: {
          description: string
          enabled?: boolean
          key: string
          updated_at?: string
        }
        Update: {
          description?: string
          enabled?: boolean
          key?: string
          updated_at?: string
        }
        Relationships: []
      }
      feedback: {
        Row: {
          admin_notes: string | null
          app_version: string | null
          category: string
          created_at: string
          device_info: Json | null
          hidden_at: string | null
          id: string
          message: string
          metadata: Json | null
          module: string
          player_id: string | null
          screenshot_urls: string[] | null
          status: string
          subject: string
          updated_at: string
          upvote_count: number
          visibility: string
        }
        Insert: {
          admin_notes?: string | null
          app_version?: string | null
          category: string
          created_at?: string
          device_info?: Json | null
          hidden_at?: string | null
          id?: string
          message: string
          metadata?: Json | null
          module?: string
          player_id?: string | null
          screenshot_urls?: string[] | null
          status?: string
          subject: string
          updated_at?: string
          upvote_count?: number
          visibility?: string
        }
        Update: {
          admin_notes?: string | null
          app_version?: string | null
          category?: string
          created_at?: string
          device_info?: Json | null
          hidden_at?: string | null
          id?: string
          message?: string
          metadata?: Json | null
          module?: string
          player_id?: string | null
          screenshot_urls?: string[] | null
          status?: string
          subject?: string
          updated_at?: string
          upvote_count?: number
          visibility?: string
        }
        Relationships: [
          {
            foreignKeyName: "feedback_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      feedback_sender: {
        Row: {
          app_version: string | null
          device_info: Json | null
          feedback_id: string
          player_id: string | null
        }
        Insert: {
          app_version?: string | null
          device_info?: Json | null
          feedback_id: string
          player_id?: string | null
        }
        Update: {
          app_version?: string | null
          device_info?: Json | null
          feedback_id?: string
          player_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "feedback_sender_feedback_id_fkey"
            columns: ["feedback_id"]
            isOneToOne: true
            referencedRelation: "feedback"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "feedback_sender_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      feedback_vote: {
        Row: {
          created_at: string
          feedback_id: string
          player_id: string
        }
        Insert: {
          created_at?: string
          feedback_id: string
          player_id: string
        }
        Update: {
          created_at?: string
          feedback_id?: string
          player_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "feedback_vote_feedback_id_fkey"
            columns: ["feedback_id"]
            isOneToOne: false
            referencedRelation: "feedback"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "feedback_vote_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      file: {
        Row: {
          created_at: string
          deleted_at: string | null
          duration_seconds: number | null
          file_size: number
          file_type: Database["public"]["Enums"]["file_type_enum"]
          id: string
          is_deleted: boolean
          metadata: Json | null
          mime_type: string
          original_name: string
          storage_key: string
          storage_provider: Database["public"]["Enums"]["storage_provider_enum"]
          thumbnail_status: string | null
          thumbnail_url: string | null
          updated_at: string
          uploaded_by: string
          url: string
        }
        Insert: {
          created_at?: string
          deleted_at?: string | null
          duration_seconds?: number | null
          file_size: number
          file_type: Database["public"]["Enums"]["file_type_enum"]
          id?: string
          is_deleted?: boolean
          metadata?: Json | null
          mime_type: string
          original_name: string
          storage_key: string
          storage_provider?: Database["public"]["Enums"]["storage_provider_enum"]
          thumbnail_status?: string | null
          thumbnail_url?: string | null
          updated_at?: string
          uploaded_by: string
          url: string
        }
        Update: {
          created_at?: string
          deleted_at?: string | null
          duration_seconds?: number | null
          file_size?: number
          file_type?: Database["public"]["Enums"]["file_type_enum"]
          id?: string
          is_deleted?: boolean
          metadata?: Json | null
          mime_type?: string
          original_name?: string
          storage_key?: string
          storage_provider?: Database["public"]["Enums"]["storage_provider_enum"]
          thumbnail_status?: string | null
          thumbnail_url?: string | null
          updated_at?: string
          uploaded_by?: string
          url?: string
        }
        Relationships: [
          {
            foreignKeyName: "file_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      group_activity: {
        Row: {
          activity_type: string
          created_at: string
          id: string
          metadata: Json | null
          network_id: string
          player_id: string
          related_entity_id: string | null
        }
        Insert: {
          activity_type: string
          created_at?: string
          id?: string
          metadata?: Json | null
          network_id: string
          player_id: string
          related_entity_id?: string | null
        }
        Update: {
          activity_type?: string
          created_at?: string
          id?: string
          metadata?: Json | null
          network_id?: string
          player_id?: string
          related_entity_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "group_activity_network_id_fkey"
            columns: ["network_id"]
            isOneToOne: false
            referencedRelation: "network"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_activity_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      instructor_profile: {
        Row: {
          avatar_url: string | null
          bio: string | null
          certifications: Json | null
          created_at: string
          currency: string | null
          display_name: string
          email: string | null
          hourly_rate_cents: number | null
          id: string
          is_active: boolean
          is_external: boolean
          organization_id: string
          organization_member_id: string | null
          phone: string | null
          specializations: Json | null
          updated_at: string
        }
        Insert: {
          avatar_url?: string | null
          bio?: string | null
          certifications?: Json | null
          created_at?: string
          currency?: string | null
          display_name: string
          email?: string | null
          hourly_rate_cents?: number | null
          id?: string
          is_active?: boolean
          is_external?: boolean
          organization_id: string
          organization_member_id?: string | null
          phone?: string | null
          specializations?: Json | null
          updated_at?: string
        }
        Update: {
          avatar_url?: string | null
          bio?: string | null
          certifications?: Json | null
          created_at?: string
          currency?: string | null
          display_name?: string
          email?: string | null
          hourly_rate_cents?: number | null
          id?: string
          is_active?: boolean
          is_external?: boolean
          organization_id?: string
          organization_member_id?: string | null
          phone?: string | null
          specializations?: Json | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "instructor_profile_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_profile_organization_member_id_fkey"
            columns: ["organization_member_id"]
            isOneToOne: false
            referencedRelation: "organization_member"
            referencedColumns: ["id"]
          },
        ]
      }
      invitation: {
        Row: {
          accepted_at: string | null
          admin_role: Database["public"]["Enums"]["admin_role_enum"] | null
          created_at: string
          email: string | null
          expires_at: string
          id: string
          invited_user_id: string | null
          inviter_id: string
          metadata: Json | null
          organization_id: string | null
          phone: string | null
          revoke_reason: string | null
          revoked_at: string | null
          revoked_by: string | null
          role: Database["public"]["Enums"]["app_role_enum"]
          source: Database["public"]["Enums"]["invite_source_enum"]
          status: Database["public"]["Enums"]["invite_status_enum"]
          token: string
          updated_at: string
        }
        Insert: {
          accepted_at?: string | null
          admin_role?: Database["public"]["Enums"]["admin_role_enum"] | null
          created_at?: string
          email?: string | null
          expires_at: string
          id?: string
          invited_user_id?: string | null
          inviter_id: string
          metadata?: Json | null
          organization_id?: string | null
          phone?: string | null
          revoke_reason?: string | null
          revoked_at?: string | null
          revoked_by?: string | null
          role?: Database["public"]["Enums"]["app_role_enum"]
          source?: Database["public"]["Enums"]["invite_source_enum"]
          status?: Database["public"]["Enums"]["invite_status_enum"]
          token: string
          updated_at?: string
        }
        Update: {
          accepted_at?: string | null
          admin_role?: Database["public"]["Enums"]["admin_role_enum"] | null
          created_at?: string
          email?: string | null
          expires_at?: string
          id?: string
          invited_user_id?: string | null
          inviter_id?: string
          metadata?: Json | null
          organization_id?: string | null
          phone?: string | null
          revoke_reason?: string | null
          revoked_at?: string | null
          revoked_by?: string | null
          role?: Database["public"]["Enums"]["app_role_enum"]
          source?: Database["public"]["Enums"]["invite_source_enum"]
          status?: Database["public"]["Enums"]["invite_status_enum"]
          token?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "invitation_invited_user_id_fkey"
            columns: ["invited_user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "invitation_inviter_id_fkey"
            columns: ["inviter_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "invitation_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "invitation_revoked_by_fkey"
            columns: ["revoked_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      league_invite_links: {
        Row: {
          created_at: string
          created_by: string
          expires_at: string | null
          id: string
          kind: string
          label: string | null
          league_id: string
          max_uses: number | null
          revoked_at: string | null
          token: string
          uses: number
        }
        Insert: {
          created_at?: string
          created_by: string
          expires_at?: string | null
          id?: string
          kind?: string
          label?: string | null
          league_id: string
          max_uses?: number | null
          revoked_at?: string | null
          token: string
          uses?: number
        }
        Update: {
          created_at?: string
          created_by?: string
          expires_at?: string | null
          id?: string
          kind?: string
          label?: string | null
          league_id?: string
          max_uses?: number | null
          revoked_at?: string | null
          token?: string
          uses?: number
        }
        Relationships: [
          {
            foreignKeyName: "league_invite_links_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "league_invite_links_league_id_fkey"
            columns: ["league_id"]
            isOneToOne: false
            referencedRelation: "leagues"
            referencedColumns: ["id"]
          },
        ]
      }
      league_member_waitlist: {
        Row: {
          id: string
          joined_at: string
          league_id: string
          position: number
          promoted_at: string | null
          user_id: string
        }
        Insert: {
          id?: string
          joined_at?: string
          league_id: string
          position: number
          promoted_at?: string | null
          user_id: string
        }
        Update: {
          id?: string
          joined_at?: string
          league_id?: string
          position?: number
          promoted_at?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "league_member_waitlist_league_id_fkey"
            columns: ["league_id"]
            isOneToOne: false
            referencedRelation: "leagues"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "league_member_waitlist_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      league_members: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          created_at?: string
          id?: string
          invited_by?: string | null
          joined_at?: string
          league_id: string
          left_at?: string | null
          role?: Database["public"]["Enums"]["league_role"]
          status?: Database["public"]["Enums"]["league_member_status"]
          suspended_at?: string | null
          suspended_reason?: string | null
          suspended_until?: string | null
          updated_at?: string
          user_id: string
          version?: number
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          created_at?: string
          id?: string
          invited_by?: string | null
          joined_at?: string
          league_id?: string
          left_at?: string | null
          role?: Database["public"]["Enums"]["league_role"]
          status?: Database["public"]["Enums"]["league_member_status"]
          suspended_at?: string | null
          suspended_reason?: string | null
          suspended_until?: string | null
          updated_at?: string
          user_id?: string
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "league_members_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "league_members_invited_by_fkey"
            columns: ["invited_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "league_members_league_id_fkey"
            columns: ["league_id"]
            isOneToOne: false
            referencedRelation: "leagues"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "league_members_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      leagues: {
        Row: {
          categories: string[]
          closed_at: string | null
          closed_reason: string | null
          created_at: string
          default_rules: Json
          description: string | null
          facility_id: string | null
          id: string
          join_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          level: string | null
          logo_url: string | null
          market_id: string | null
          max_rating: number | null
          member_capacity: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_id: string
          sport_id: string
          status: Database["public"]["Enums"]["league_status"]
          surfaces: string[]
          updated_at: string
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
          waitlist_enabled: boolean
        }
        Insert: {
          categories?: string[]
          closed_at?: string | null
          closed_reason?: string | null
          created_at?: string
          default_rules?: Json
          description?: string | null
          facility_id?: string | null
          id?: string
          join_mode?: Database["public"]["Enums"]["tournament_registration_mode"]
          level?: string | null
          logo_url?: string | null
          market_id?: string | null
          max_rating?: number | null
          member_capacity?: number | null
          min_rating?: number | null
          min_reputation?: number | null
          name: string
          network_id?: string | null
          organizer_id: string
          sport_id: string
          status?: Database["public"]["Enums"]["league_status"]
          surfaces?: string[]
          updated_at?: string
          venue_name?: string | null
          version?: number
          visibility?: Database["public"]["Enums"]["tournament_visibility"]
          waitlist_enabled?: boolean
        }
        Update: {
          categories?: string[]
          closed_at?: string | null
          closed_reason?: string | null
          created_at?: string
          default_rules?: Json
          description?: string | null
          facility_id?: string | null
          id?: string
          join_mode?: Database["public"]["Enums"]["tournament_registration_mode"]
          level?: string | null
          logo_url?: string | null
          market_id?: string | null
          max_rating?: number | null
          member_capacity?: number | null
          min_rating?: number | null
          min_reputation?: number | null
          name?: string
          network_id?: string | null
          organizer_id?: string
          sport_id?: string
          status?: Database["public"]["Enums"]["league_status"]
          surfaces?: string[]
          updated_at?: string
          venue_name?: string | null
          version?: number
          visibility?: Database["public"]["Enums"]["tournament_visibility"]
          waitlist_enabled?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "leagues_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leagues_market_id_fkey"
            columns: ["market_id"]
            isOneToOne: false
            referencedRelation: "market"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leagues_network_id_fkey"
            columns: ["network_id"]
            isOneToOne: false
            referencedRelation: "network"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leagues_organizer_id_fkey"
            columns: ["organizer_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leagues_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      leagues_tournaments_audit: {
        Row: {
          action: string
          actor_id: string
          entity_id: string
          id: string
          occurred_at: string
          payload_after: Json | null
          payload_before: Json | null
          scope: Database["public"]["Enums"]["audit_scope"]
        }
        Insert: {
          action: string
          actor_id: string
          entity_id: string
          id?: string
          occurred_at?: string
          payload_after?: Json | null
          payload_before?: Json | null
          scope: Database["public"]["Enums"]["audit_scope"]
        }
        Update: {
          action?: string
          actor_id?: string
          entity_id?: string
          id?: string
          occurred_at?: string
          payload_after?: Json | null
          payload_before?: Json | null
          scope?: Database["public"]["Enums"]["audit_scope"]
        }
        Relationships: [
          {
            foreignKeyName: "leagues_tournaments_audit_actor_id_fkey"
            columns: ["actor_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      lt_pairing_booking: {
        Row: {
          accepted_at: string | null
          accepted_by: string | null
          booked_at: string
          booked_by: string
          match_id: string
          tentative_until: string
          tournament_match_id: string
        }
        Insert: {
          accepted_at?: string | null
          accepted_by?: string | null
          booked_at?: string
          booked_by: string
          match_id: string
          tentative_until: string
          tournament_match_id: string
        }
        Update: {
          accepted_at?: string | null
          accepted_by?: string | null
          booked_at?: string
          booked_by?: string
          match_id?: string
          tentative_until?: string
          tournament_match_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "lt_pairing_booking_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "lt_pairing_booking_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "lt_pairing_booking_tournament_match_id_fkey"
            columns: ["tournament_match_id"]
            isOneToOne: true
            referencedRelation: "tournament_matches"
            referencedColumns: ["id"]
          },
        ]
      }
      lt_participation_terms: {
        Row: {
          published_at: string
          url_en: string
          url_fr: string
          version: number
        }
        Insert: {
          published_at?: string
          url_en: string
          url_fr: string
          version: number
        }
        Update: {
          published_at?: string
          url_en?: string
          url_fr?: string
          version?: number
        }
        Relationships: []
      }
      lt_payment_alert: {
        Row: {
          claimed_until: string | null
          detail: string
          first_seen_at: string
          key: string
          kind: string
          last_seen_at: string
          notified_at: string | null
          remind: boolean
          resolved_at: string | null
          title: string
        }
        Insert: {
          claimed_until?: string | null
          detail: string
          first_seen_at?: string
          key: string
          kind: string
          last_seen_at?: string
          notified_at?: string | null
          remind: boolean
          resolved_at?: string | null
          title: string
        }
        Update: {
          claimed_until?: string | null
          detail?: string
          first_seen_at?: string
          key?: string
          kind?: string
          last_seen_at?: string
          notified_at?: string | null
          remind?: boolean
          resolved_at?: string | null
          title?: string
        }
        Relationships: []
      }
      lt_registration_payment: {
        Row: {
          amount_charged_cents: number
          created_at: string
          credit_applied_cents: number
          credit_refund_cents: number
          currency: string
          dispute_status: string | null
          entry_cents: number
          entry_tax_cents: number
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          expires_at: string | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_tax_cents: number
          id: string
          organizer_amount_cents: number
          organizer_id: string
          payer_user_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refund_amount_cents: number
          refund_due_at: string | null
          refunded_at: string | null
          released_at: string | null
          released_transfer_id: string | null
          season_id: string | null
          season_user_id: string | null
          service_fee_cents: number
          settling_until: string | null
          status: Database["public"]["Enums"]["lt_payment_status_enum"]
          stripe_charge_id: string | null
          stripe_customer_id: string | null
          stripe_payment_intent_id: string | null
          stripe_payout_id: string | null
          stripe_receipt_url: string | null
          tournament_registration_id: string | null
          updated_at: string
          version: number
        }
        Insert: {
          amount_charged_cents: number
          created_at?: string
          credit_applied_cents?: number
          credit_refund_cents?: number
          currency?: string
          dispute_status?: string | null
          entry_cents: number
          entry_tax_cents?: number
          entry_tax_mode?: Database["public"]["Enums"]["entry_tax_mode_enum"]
          expires_at?: string | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_tax_cents?: number
          id?: string
          organizer_amount_cents: number
          organizer_id: string
          payer_user_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refund_amount_cents?: number
          refund_due_at?: string | null
          refunded_at?: string | null
          released_at?: string | null
          released_transfer_id?: string | null
          season_id?: string | null
          season_user_id?: string | null
          service_fee_cents: number
          settling_until?: string | null
          status?: Database["public"]["Enums"]["lt_payment_status_enum"]
          stripe_charge_id?: string | null
          stripe_customer_id?: string | null
          stripe_payment_intent_id?: string | null
          stripe_payout_id?: string | null
          stripe_receipt_url?: string | null
          tournament_registration_id?: string | null
          updated_at?: string
          version?: number
        }
        Update: {
          amount_charged_cents?: number
          created_at?: string
          credit_applied_cents?: number
          credit_refund_cents?: number
          currency?: string
          dispute_status?: string | null
          entry_cents?: number
          entry_tax_cents?: number
          entry_tax_mode?: Database["public"]["Enums"]["entry_tax_mode_enum"]
          expires_at?: string | null
          fee_payer?: Database["public"]["Enums"]["fee_payer_enum"]
          fee_tax_cents?: number
          id?: string
          organizer_amount_cents?: number
          organizer_id?: string
          payer_user_id?: string
          payout_timing?: Database["public"]["Enums"]["payout_timing_enum"]
          refund_amount_cents?: number
          refund_due_at?: string | null
          refunded_at?: string | null
          released_at?: string | null
          released_transfer_id?: string | null
          season_id?: string | null
          season_user_id?: string | null
          service_fee_cents?: number
          settling_until?: string | null
          status?: Database["public"]["Enums"]["lt_payment_status_enum"]
          stripe_charge_id?: string | null
          stripe_customer_id?: string | null
          stripe_payment_intent_id?: string | null
          stripe_payout_id?: string | null
          stripe_receipt_url?: string | null
          tournament_registration_id?: string | null
          updated_at?: string
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "lt_reg_payment_season_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "seasons"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "lt_reg_payment_season_user_fkey"
            columns: ["season_user_id"]
            isOneToOne: false
            referencedRelation: "season_members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "lt_registration_payment_organizer_id_fkey"
            columns: ["organizer_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "lt_registration_payment_payer_user_id_fkey"
            columns: ["payer_user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "lt_registration_payment_tournament_registration_id_fkey"
            columns: ["tournament_registration_id"]
            isOneToOne: false
            referencedRelation: "tournament_registrations"
            referencedColumns: ["id"]
          },
        ]
      }
      market: {
        Row: {
          boundary: unknown
          center: unknown
          country: Database["public"]["Enums"]["country_enum"]
          created_at: string
          currency: string
          default_locale: Database["public"]["Enums"]["locale_enum"]
          distance_unit: Database["public"]["Enums"]["distance_unit_enum"]
          id: string
          launched_at: string | null
          name: string
          slug: string
          status: Database["public"]["Enums"]["market_status_enum"]
          timezone: string
          updated_at: string
        }
        Insert: {
          boundary: unknown
          center: unknown
          country: Database["public"]["Enums"]["country_enum"]
          created_at?: string
          currency: string
          default_locale: Database["public"]["Enums"]["locale_enum"]
          distance_unit: Database["public"]["Enums"]["distance_unit_enum"]
          id?: string
          launched_at?: string | null
          name: string
          slug: string
          status?: Database["public"]["Enums"]["market_status_enum"]
          timezone: string
          updated_at?: string
        }
        Update: {
          boundary?: unknown
          center?: unknown
          country?: Database["public"]["Enums"]["country_enum"]
          created_at?: string
          currency?: string
          default_locale?: Database["public"]["Enums"]["locale_enum"]
          distance_unit?: Database["public"]["Enums"]["distance_unit_enum"]
          id?: string
          launched_at?: string | null
          name?: string
          slug?: string
          status?: Database["public"]["Enums"]["market_status_enum"]
          timezone?: string
          updated_at?: string
        }
        Relationships: []
      }
      match: {
        Row: {
          booking_captain_id: string | null
          booking_id: string | null
          booking_nudge_sent_at: string | null
          cancelled_at: string | null
          closed_at: string | null
          cost_split_type:
            | Database["public"]["Enums"]["cost_split_type_enum"]
            | null
          court_id: string | null
          court_open_alert_sent_at: string | null
          court_status: Database["public"]["Enums"]["court_status_enum"] | null
          created_at: string | null
          created_by: string
          custom_duration_minutes: number | null
          custom_latitude: number | null
          custom_longitude: number | null
          duration: Database["public"]["Enums"]["match_duration_enum"] | null
          end_time: string
          estimated_cost: number | null
          facility_id: string | null
          format: Database["public"]["Enums"]["match_format_enum"] | null
          generated_at: string | null
          host_edited_at: string | null
          id: string
          is_auto_generated: boolean | null
          is_court_free: boolean | null
          join_mode: Database["public"]["Enums"]["match_join_mode_enum"] | null
          location: unknown
          location_address: string | null
          location_name: string | null
          location_type:
            | Database["public"]["Enums"]["location_type_enum"]
            | null
          market_id: string | null
          match_date: string
          min_rating_score_id: string | null
          mutually_cancelled: boolean | null
          notes: string | null
          origin_network_id: string | null
          player_expectation: Database["public"]["Enums"]["match_type_enum"]
          preferred_opponent_gender:
            | Database["public"]["Enums"]["gender_enum"]
            | null
          recurrence_id: string | null
          sport_id: string
          start_time: string
          timezone: string
          unfilled_recovery_sent_at: string | null
          updated_at: string | null
          visibility:
            | Database["public"]["Enums"]["match_visibility_enum"]
            | null
          visible_in_communities: boolean
          visible_in_groups: boolean
        }
        Insert: {
          booking_captain_id?: string | null
          booking_id?: string | null
          booking_nudge_sent_at?: string | null
          cancelled_at?: string | null
          closed_at?: string | null
          cost_split_type?:
            | Database["public"]["Enums"]["cost_split_type_enum"]
            | null
          court_id?: string | null
          court_open_alert_sent_at?: string | null
          court_status?: Database["public"]["Enums"]["court_status_enum"] | null
          created_at?: string | null
          created_by: string
          custom_duration_minutes?: number | null
          custom_latitude?: number | null
          custom_longitude?: number | null
          duration?: Database["public"]["Enums"]["match_duration_enum"] | null
          end_time: string
          estimated_cost?: number | null
          facility_id?: string | null
          format?: Database["public"]["Enums"]["match_format_enum"] | null
          generated_at?: string | null
          host_edited_at?: string | null
          id?: string
          is_auto_generated?: boolean | null
          is_court_free?: boolean | null
          join_mode?: Database["public"]["Enums"]["match_join_mode_enum"] | null
          location?: unknown
          location_address?: string | null
          location_name?: string | null
          location_type?:
            | Database["public"]["Enums"]["location_type_enum"]
            | null
          market_id?: string | null
          match_date: string
          min_rating_score_id?: string | null
          mutually_cancelled?: boolean | null
          notes?: string | null
          origin_network_id?: string | null
          player_expectation?: Database["public"]["Enums"]["match_type_enum"]
          preferred_opponent_gender?:
            | Database["public"]["Enums"]["gender_enum"]
            | null
          recurrence_id?: string | null
          sport_id: string
          start_time: string
          timezone?: string
          unfilled_recovery_sent_at?: string | null
          updated_at?: string | null
          visibility?:
            | Database["public"]["Enums"]["match_visibility_enum"]
            | null
          visible_in_communities?: boolean
          visible_in_groups?: boolean
        }
        Update: {
          booking_captain_id?: string | null
          booking_id?: string | null
          booking_nudge_sent_at?: string | null
          cancelled_at?: string | null
          closed_at?: string | null
          cost_split_type?:
            | Database["public"]["Enums"]["cost_split_type_enum"]
            | null
          court_id?: string | null
          court_open_alert_sent_at?: string | null
          court_status?: Database["public"]["Enums"]["court_status_enum"] | null
          created_at?: string | null
          created_by?: string
          custom_duration_minutes?: number | null
          custom_latitude?: number | null
          custom_longitude?: number | null
          duration?: Database["public"]["Enums"]["match_duration_enum"] | null
          end_time?: string
          estimated_cost?: number | null
          facility_id?: string | null
          format?: Database["public"]["Enums"]["match_format_enum"] | null
          generated_at?: string | null
          host_edited_at?: string | null
          id?: string
          is_auto_generated?: boolean | null
          is_court_free?: boolean | null
          join_mode?: Database["public"]["Enums"]["match_join_mode_enum"] | null
          location?: unknown
          location_address?: string | null
          location_name?: string | null
          location_type?:
            | Database["public"]["Enums"]["location_type_enum"]
            | null
          market_id?: string | null
          match_date?: string
          min_rating_score_id?: string | null
          mutually_cancelled?: boolean | null
          notes?: string | null
          origin_network_id?: string | null
          player_expectation?: Database["public"]["Enums"]["match_type_enum"]
          preferred_opponent_gender?:
            | Database["public"]["Enums"]["gender_enum"]
            | null
          recurrence_id?: string | null
          sport_id?: string
          start_time?: string
          timezone?: string
          unfilled_recovery_sent_at?: string | null
          updated_at?: string | null
          visibility?:
            | Database["public"]["Enums"]["match_visibility_enum"]
            | null
          visible_in_communities?: boolean
          visible_in_groups?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "match_booking_captain_id_fkey"
            columns: ["booking_captain_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "booking"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_market_id_fkey"
            columns: ["market_id"]
            isOneToOne: false
            referencedRelation: "market"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_min_rating_score_id_fkey"
            columns: ["min_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_origin_network_id_fkey"
            columns: ["origin_network_id"]
            isOneToOne: false
            referencedRelation: "network"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_recurrence_id_fkey"
            columns: ["recurrence_id"]
            isOneToOne: false
            referencedRelation: "match_recurrence"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      match_feedback: {
        Row: {
          comments: string | null
          created_at: string
          id: string
          level_assessment:
            | Database["public"]["Enums"]["opponent_level_assessment_enum"]
            | null
          match_id: string
          opponent_id: string
          reviewer_id: string
          showed_up: boolean
          star_rating: number | null
          was_late: boolean | null
        }
        Insert: {
          comments?: string | null
          created_at?: string
          id?: string
          level_assessment?:
            | Database["public"]["Enums"]["opponent_level_assessment_enum"]
            | null
          match_id: string
          opponent_id: string
          reviewer_id: string
          showed_up: boolean
          star_rating?: number | null
          was_late?: boolean | null
        }
        Update: {
          comments?: string | null
          created_at?: string
          id?: string
          level_assessment?:
            | Database["public"]["Enums"]["opponent_level_assessment_enum"]
            | null
          match_id?: string
          opponent_id?: string
          reviewer_id?: string
          showed_up?: boolean
          star_rating?: number | null
          was_late?: boolean | null
        }
        Relationships: [
          {
            foreignKeyName: "match_feedback_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_feedback_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "match_feedback_opponent_id_fkey"
            columns: ["opponent_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_feedback_reviewer_id_fkey"
            columns: ["reviewer_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      match_interest: {
        Row: {
          created_at: string | null
          email: string
          id: number
          ip_address: string | null
          locale: string
          location: string | null
          match_id: string
          name: string | null
        }
        Insert: {
          created_at?: string | null
          email: string
          id?: never
          ip_address?: string | null
          locale?: string
          location?: string | null
          match_id: string
          name?: string | null
        }
        Update: {
          created_at?: string | null
          email?: string
          id?: never
          ip_address?: string | null
          locale?: string
          location?: string | null
          match_id?: string
          name?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "match_interest_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_interest_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
        ]
      }
      match_network: {
        Row: {
          id: string
          match_id: string
          network_id: string
          posted_at: string
          posted_by: string
        }
        Insert: {
          id?: string
          match_id: string
          network_id: string
          posted_at?: string
          posted_by: string
        }
        Update: {
          id?: string
          match_id?: string
          network_id?: string
          posted_at?: string
          posted_by?: string
        }
        Relationships: [
          {
            foreignKeyName: "match_network_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_network_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "match_network_network_id_fkey"
            columns: ["network_id"]
            isOneToOne: false
            referencedRelation: "network"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_network_posted_by_fkey"
            columns: ["posted_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      match_outcome_answer: {
        Row: {
          cancellation_notes: string | null
          cancellation_reason:
            | Database["public"]["Enums"]["cancellation_reason_enum"]
            | null
          outcome: Database["public"]["Enums"]["match_outcome_enum"] | null
          participant_id: string
          player_id: string
          updated_at: string
        }
        Insert: {
          cancellation_notes?: string | null
          cancellation_reason?:
            | Database["public"]["Enums"]["cancellation_reason_enum"]
            | null
          outcome?: Database["public"]["Enums"]["match_outcome_enum"] | null
          participant_id: string
          player_id: string
          updated_at?: string
        }
        Update: {
          cancellation_notes?: string | null
          cancellation_reason?:
            | Database["public"]["Enums"]["cancellation_reason_enum"]
            | null
          outcome?: Database["public"]["Enums"]["match_outcome_enum"] | null
          participant_id?: string
          player_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "match_outcome_answer_participant_id_fkey"
            columns: ["participant_id"]
            isOneToOne: true
            referencedRelation: "match_participant"
            referencedColumns: ["id"]
          },
        ]
      }
      match_participant: {
        Row: {
          aggregated_at: string | null
          cancellation_notes: string | null
          cancellation_reason:
            | Database["public"]["Enums"]["cancellation_reason_enum"]
            | null
          check_in_verified: boolean
          checked_in_at: string | null
          created_at: string | null
          expired_at: string | null
          feedback_completed: boolean
          feedback_reminder_sent_at: string | null
          has_paid: boolean
          id: string
          initial_feedback_notification_sent_at: string | null
          is_host: boolean | null
          joined_at: string | null
          match_check_in_reminder_sent_at: string | null
          match_id: string
          match_outcome:
            | Database["public"]["Enums"]["match_outcome_enum"]
            | null
          match_starting_soon_sent_at: string | null
          payment_intent_id: string | null
          player_id: string
          requested_at: string | null
          responded_at: string | null
          score: number | null
          showed_up: boolean | null
          star_rating: number | null
          status:
            | Database["public"]["Enums"]["match_participant_status_enum"]
            | null
          team_number: number | null
          updated_at: string | null
          was_late: boolean | null
        }
        Insert: {
          aggregated_at?: string | null
          cancellation_notes?: string | null
          cancellation_reason?:
            | Database["public"]["Enums"]["cancellation_reason_enum"]
            | null
          check_in_verified?: boolean
          checked_in_at?: string | null
          created_at?: string | null
          expired_at?: string | null
          feedback_completed?: boolean
          feedback_reminder_sent_at?: string | null
          has_paid?: boolean
          id?: string
          initial_feedback_notification_sent_at?: string | null
          is_host?: boolean | null
          joined_at?: string | null
          match_check_in_reminder_sent_at?: string | null
          match_id: string
          match_outcome?:
            | Database["public"]["Enums"]["match_outcome_enum"]
            | null
          match_starting_soon_sent_at?: string | null
          payment_intent_id?: string | null
          player_id: string
          requested_at?: string | null
          responded_at?: string | null
          score?: number | null
          showed_up?: boolean | null
          star_rating?: number | null
          status?:
            | Database["public"]["Enums"]["match_participant_status_enum"]
            | null
          team_number?: number | null
          updated_at?: string | null
          was_late?: boolean | null
        }
        Update: {
          aggregated_at?: string | null
          cancellation_notes?: string | null
          cancellation_reason?:
            | Database["public"]["Enums"]["cancellation_reason_enum"]
            | null
          check_in_verified?: boolean
          checked_in_at?: string | null
          created_at?: string | null
          expired_at?: string | null
          feedback_completed?: boolean
          feedback_reminder_sent_at?: string | null
          has_paid?: boolean
          id?: string
          initial_feedback_notification_sent_at?: string | null
          is_host?: boolean | null
          joined_at?: string | null
          match_check_in_reminder_sent_at?: string | null
          match_id?: string
          match_outcome?:
            | Database["public"]["Enums"]["match_outcome_enum"]
            | null
          match_starting_soon_sent_at?: string | null
          payment_intent_id?: string | null
          player_id?: string
          requested_at?: string | null
          responded_at?: string | null
          score?: number | null
          showed_up?: boolean | null
          star_rating?: number | null
          status?:
            | Database["public"]["Enums"]["match_participant_status_enum"]
            | null
          team_number?: number | null
          updated_at?: string | null
          was_late?: boolean | null
        }
        Relationships: [
          {
            foreignKeyName: "match_participant_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_participant_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "match_participant_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      match_player_review: {
        Row: {
          aggregated_at: string | null
          participant_id: string
          player_id: string
          showed_up: boolean | null
          star_rating: number | null
          was_late: boolean | null
        }
        Insert: {
          aggregated_at?: string | null
          participant_id: string
          player_id: string
          showed_up?: boolean | null
          star_rating?: number | null
          was_late?: boolean | null
        }
        Update: {
          aggregated_at?: string | null
          participant_id?: string
          player_id?: string
          showed_up?: boolean | null
          star_rating?: number | null
          was_late?: boolean | null
        }
        Relationships: [
          {
            foreignKeyName: "match_player_review_participant_id_fkey"
            columns: ["participant_id"]
            isOneToOne: true
            referencedRelation: "match_participant"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_player_review_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      match_recurrence: {
        Row: {
          created_at: string
          created_by: string
          id: string
          interval_weeks: number
          last_generated_at: string | null
          stopped_at: string | null
          stopped_by: string | null
          template_match_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          created_by: string
          id?: string
          interval_weeks?: number
          last_generated_at?: string | null
          stopped_at?: string | null
          stopped_by?: string | null
          template_match_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          created_by?: string
          id?: string
          interval_weeks?: number
          last_generated_at?: string | null
          stopped_at?: string | null
          stopped_by?: string | null
          template_match_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "match_recurrence_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_recurrence_stopped_by_fkey"
            columns: ["stopped_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_recurrence_template_match_id_fkey"
            columns: ["template_match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_recurrence_template_match_id_fkey"
            columns: ["template_match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
        ]
      }
      match_report: {
        Row: {
          created_at: string
          details: string | null
          id: string
          match_id: string
          priority: Database["public"]["Enums"]["match_report_priority_enum"]
          reason: Database["public"]["Enums"]["match_report_reason_enum"]
          reported_id: string
          reporter_id: string
          reviewed_at: string | null
          reviewed_by: string | null
          status: Database["public"]["Enums"]["match_report_status_enum"]
        }
        Insert: {
          created_at?: string
          details?: string | null
          id?: string
          match_id: string
          priority: Database["public"]["Enums"]["match_report_priority_enum"]
          reason: Database["public"]["Enums"]["match_report_reason_enum"]
          reported_id: string
          reporter_id: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["match_report_status_enum"]
        }
        Update: {
          created_at?: string
          details?: string | null
          id?: string
          match_id?: string
          priority?: Database["public"]["Enums"]["match_report_priority_enum"]
          reason?: Database["public"]["Enums"]["match_report_reason_enum"]
          reported_id?: string
          reporter_id?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["match_report_status_enum"]
        }
        Relationships: [
          {
            foreignKeyName: "match_report_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_report_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "match_report_reported_id_fkey"
            columns: ["reported_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_report_reporter_id_fkey"
            columns: ["reporter_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_report_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      match_result: {
        Row: {
          confirmation_deadline: string | null
          confirmed_by: string | null
          created_at: string | null
          dispute_reason: string | null
          disputed: boolean | null
          id: string
          is_verified: boolean | null
          match_id: string
          rebuttal_deadline: string | null
          rebuttal_sets: Json | null
          rebuttal_submitted_at: string | null
          rebuttal_submitted_by: string | null
          rebuttal_team1_score: number | null
          rebuttal_team2_score: number | null
          rebuttal_winning_team: number | null
          submitted_by: string | null
          team1_score: number | null
          team2_score: number | null
          updated_at: string | null
          verified_at: string | null
          winning_team: number | null
        }
        Insert: {
          confirmation_deadline?: string | null
          confirmed_by?: string | null
          created_at?: string | null
          dispute_reason?: string | null
          disputed?: boolean | null
          id?: string
          is_verified?: boolean | null
          match_id: string
          rebuttal_deadline?: string | null
          rebuttal_sets?: Json | null
          rebuttal_submitted_at?: string | null
          rebuttal_submitted_by?: string | null
          rebuttal_team1_score?: number | null
          rebuttal_team2_score?: number | null
          rebuttal_winning_team?: number | null
          submitted_by?: string | null
          team1_score?: number | null
          team2_score?: number | null
          updated_at?: string | null
          verified_at?: string | null
          winning_team?: number | null
        }
        Update: {
          confirmation_deadline?: string | null
          confirmed_by?: string | null
          created_at?: string | null
          dispute_reason?: string | null
          disputed?: boolean | null
          id?: string
          is_verified?: boolean | null
          match_id?: string
          rebuttal_deadline?: string | null
          rebuttal_sets?: Json | null
          rebuttal_submitted_at?: string | null
          rebuttal_submitted_by?: string | null
          rebuttal_team1_score?: number | null
          rebuttal_team2_score?: number | null
          rebuttal_winning_team?: number | null
          submitted_by?: string | null
          team1_score?: number | null
          team2_score?: number | null
          updated_at?: string | null
          verified_at?: string | null
          winning_team?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "match_result_confirmed_by_fkey"
            columns: ["confirmed_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_result_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: true
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_result_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: true
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "match_result_rebuttal_submitted_by_fkey"
            columns: ["rebuttal_submitted_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_result_submitted_by_fkey"
            columns: ["submitted_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      match_set: {
        Row: {
          created_at: string | null
          id: string
          match_result_id: string
          set_number: number
          team1_score: number
          team2_score: number
        }
        Insert: {
          created_at?: string | null
          id?: string
          match_result_id: string
          set_number: number
          team1_score: number
          team2_score: number
        }
        Update: {
          created_at?: string | null
          id?: string
          match_result_id?: string
          set_number?: number
          team1_score?: number
          team2_score?: number
        }
        Relationships: [
          {
            foreignKeyName: "match_set_match_result_id_fkey"
            columns: ["match_result_id"]
            isOneToOne: false
            referencedRelation: "match_result"
            referencedColumns: ["id"]
          },
        ]
      }
      match_share: {
        Row: {
          created_at: string
          expires_at: string | null
          id: string
          match_id: string
          share_channel: Database["public"]["Enums"]["share_channel_enum"]
          share_link_token: string | null
          shared_at: string
          shared_by: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          expires_at?: string | null
          id?: string
          match_id: string
          share_channel: Database["public"]["Enums"]["share_channel_enum"]
          share_link_token?: string | null
          shared_at?: string
          shared_by: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          expires_at?: string | null
          id?: string
          match_id?: string
          share_channel?: Database["public"]["Enums"]["share_channel_enum"]
          share_link_token?: string | null
          shared_at?: string
          shared_by?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "match_share_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_share_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "match_share_shared_by_fkey"
            columns: ["shared_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      match_share_recipient: {
        Row: {
          contact_id: string | null
          contact_list_id: string | null
          converted_player_id: string | null
          created_at: string
          id: string
          recipient_email: string | null
          recipient_name: string
          recipient_phone: string | null
          responded_at: string | null
          response_note: string | null
          sent_at: string | null
          share_id: string
          status: Database["public"]["Enums"]["share_status_enum"]
          updated_at: string
          viewed_at: string | null
        }
        Insert: {
          contact_id?: string | null
          contact_list_id?: string | null
          converted_player_id?: string | null
          created_at?: string
          id?: string
          recipient_email?: string | null
          recipient_name: string
          recipient_phone?: string | null
          responded_at?: string | null
          response_note?: string | null
          sent_at?: string | null
          share_id: string
          status?: Database["public"]["Enums"]["share_status_enum"]
          updated_at?: string
          viewed_at?: string | null
        }
        Update: {
          contact_id?: string | null
          contact_list_id?: string | null
          converted_player_id?: string | null
          created_at?: string
          id?: string
          recipient_email?: string | null
          recipient_name?: string
          recipient_phone?: string | null
          responded_at?: string | null
          response_note?: string | null
          sent_at?: string | null
          share_id?: string
          status?: Database["public"]["Enums"]["share_status_enum"]
          updated_at?: string
          viewed_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "match_share_recipient_contact_id_fkey"
            columns: ["contact_id"]
            isOneToOne: false
            referencedRelation: "shared_contact"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_share_recipient_contact_list_id_fkey"
            columns: ["contact_list_id"]
            isOneToOne: false
            referencedRelation: "shared_contact_list"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_share_recipient_converted_player_id_fkey"
            columns: ["converted_player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_share_recipient_share_id_fkey"
            columns: ["share_id"]
            isOneToOne: false
            referencedRelation: "match_share"
            referencedColumns: ["id"]
          },
        ]
      }
      match_smoke_test_lead: {
        Row: {
          amount_cents: number | null
          city: string | null
          created_at: string
          credits: number | null
          email: string | null
          facility_id: string | null
          facility_preference: string | null
          home_city: string | null
          home_region: string | null
          id: string
          langue: string | null
          liquidity_pct_shown: number | null
          liquidity_players_shown: number | null
          location_type: string
          match_format: string | null
          match_nature: string | null
          max_distance_km: number | null
          payment_intent_id: string | null
          phone: string | null
          phone_verified: boolean
          plan_tier: string | null
          postal_code: string | null
          rating: string
          session_id: string | null
          sport: string | null
          time_slot: string
          variant_price_cents: number | null
          variant_valueprop: string | null
          verified_at: string | null
        }
        Insert: {
          amount_cents?: number | null
          city?: string | null
          created_at?: string
          credits?: number | null
          email?: string | null
          facility_id?: string | null
          facility_preference?: string | null
          home_city?: string | null
          home_region?: string | null
          id?: string
          langue?: string | null
          liquidity_pct_shown?: number | null
          liquidity_players_shown?: number | null
          location_type: string
          match_format?: string | null
          match_nature?: string | null
          max_distance_km?: number | null
          payment_intent_id?: string | null
          phone?: string | null
          phone_verified?: boolean
          plan_tier?: string | null
          postal_code?: string | null
          rating: string
          session_id?: string | null
          sport?: string | null
          time_slot: string
          variant_price_cents?: number | null
          variant_valueprop?: string | null
          verified_at?: string | null
        }
        Update: {
          amount_cents?: number | null
          city?: string | null
          created_at?: string
          credits?: number | null
          email?: string | null
          facility_id?: string | null
          facility_preference?: string | null
          home_city?: string | null
          home_region?: string | null
          id?: string
          langue?: string | null
          liquidity_pct_shown?: number | null
          liquidity_players_shown?: number | null
          location_type?: string
          match_format?: string | null
          match_nature?: string | null
          max_distance_km?: number | null
          payment_intent_id?: string | null
          phone?: string | null
          phone_verified?: boolean
          plan_tier?: string | null
          postal_code?: string | null
          rating?: string
          session_id?: string | null
          sport?: string | null
          time_slot?: string
          variant_price_cents?: number | null
          variant_valueprop?: string | null
          verified_at?: string | null
        }
        Relationships: []
      }
      match_smoke_test_phone_code: {
        Row: {
          code: string
          created_at: string
          expires_at: string
          id: string
          payment_intent_id: string
          phone: string
          used: boolean
          used_at: string | null
        }
        Insert: {
          code: string
          created_at?: string
          expires_at: string
          id?: string
          payment_intent_id: string
          phone: string
          used?: boolean
          used_at?: string | null
        }
        Update: {
          code?: string
          created_at?: string
          expires_at?: string
          id?: string
          payment_intent_id?: string
          phone?: string
          used?: boolean
          used_at?: string | null
        }
        Relationships: []
      }
      match_time_suggestion: {
        Row: {
          created_at: string
          id: string
          match_id: string
          note: string | null
          resolved_at: string | null
          resolved_by: string | null
          status: string
          suggested_start_time: string
          suggester_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          match_id: string
          note?: string | null
          resolved_at?: string | null
          resolved_by?: string | null
          status?: string
          suggested_start_time: string
          suggester_id: string
        }
        Update: {
          created_at?: string
          id?: string
          match_id?: string
          note?: string | null
          resolved_at?: string | null
          resolved_by?: string | null
          status?: string
          suggested_start_time?: string
          suggester_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "match_time_suggestion_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_time_suggestion_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "match_time_suggestion_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_time_suggestion_suggester_id_fkey"
            columns: ["suggester_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      match_time_vote: {
        Row: {
          created_at: string
          id: string
          message_id: string
          option_index: number
          player_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          message_id: string
          option_index: number
          player_id: string
        }
        Update: {
          created_at?: string
          id?: string
          message_id?: string
          option_index?: number
          player_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "match_time_vote_message_id_fkey"
            columns: ["message_id"]
            isOneToOne: false
            referencedRelation: "message"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_time_vote_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      message: {
        Row: {
          content: string
          conversation_id: string
          created_at: string | null
          deleted_at: string | null
          edited_at: string | null
          id: string
          is_edited: boolean | null
          message_type: string
          metadata: Json | null
          read_by: Json | null
          reply_to_message_id: string | null
          search_vector: unknown
          sender_id: string
          status: Database["public"]["Enums"]["message_status"] | null
          updated_at: string | null
        }
        Insert: {
          content: string
          conversation_id: string
          created_at?: string | null
          deleted_at?: string | null
          edited_at?: string | null
          id?: string
          is_edited?: boolean | null
          message_type?: string
          metadata?: Json | null
          read_by?: Json | null
          reply_to_message_id?: string | null
          search_vector?: unknown
          sender_id: string
          status?: Database["public"]["Enums"]["message_status"] | null
          updated_at?: string | null
        }
        Update: {
          content?: string
          conversation_id?: string
          created_at?: string | null
          deleted_at?: string | null
          edited_at?: string | null
          id?: string
          is_edited?: boolean | null
          message_type?: string
          metadata?: Json | null
          read_by?: Json | null
          reply_to_message_id?: string | null
          search_vector?: unknown
          sender_id?: string
          status?: Database["public"]["Enums"]["message_status"] | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "message_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "conversation"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_reply_to_message_id_fkey"
            columns: ["reply_to_message_id"]
            isOneToOne: false
            referencedRelation: "message"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      message_reaction: {
        Row: {
          created_at: string | null
          emoji: string
          id: string
          message_id: string
          player_id: string
        }
        Insert: {
          created_at?: string | null
          emoji: string
          id?: string
          message_id: string
          player_id: string
        }
        Update: {
          created_at?: string | null
          emoji?: string
          id?: string
          message_id?: string
          player_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "message_reaction_message_id_fkey"
            columns: ["message_id"]
            isOneToOne: false
            referencedRelation: "message"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_reaction_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      montreal_borough: {
        Row: {
          created_at: string | null
          geom: unknown
          name: string
          zone: string
        }
        Insert: {
          created_at?: string | null
          geom: unknown
          name: string
          zone: string
        }
        Update: {
          created_at?: string | null
          geom?: unknown
          name?: string
          zone?: string
        }
        Relationships: []
      }
      network: {
        Row: {
          archived_at: string | null
          certification_notes: string | null
          certified_at: string | null
          certified_by: string | null
          conversation_id: string | null
          cover_image_url: string | null
          created_at: string | null
          created_by: string
          description: string | null
          id: string
          invite_code: string | null
          is_certified: boolean | null
          is_private: boolean | null
          market_id: string | null
          max_members: number | null
          member_count: number | null
          min_rating_score_id: string | null
          name: string
          neighborhoods: string[] | null
          network_type_id: string
          reference_location: string | null
          require_certified_rating: boolean
          skill_level: Database["public"]["Enums"]["skill_level"] | null
          sport_id: string | null
          updated_at: string | null
          zone: string | null
        }
        Insert: {
          archived_at?: string | null
          certification_notes?: string | null
          certified_at?: string | null
          certified_by?: string | null
          conversation_id?: string | null
          cover_image_url?: string | null
          created_at?: string | null
          created_by: string
          description?: string | null
          id?: string
          invite_code?: string | null
          is_certified?: boolean | null
          is_private?: boolean | null
          market_id?: string | null
          max_members?: number | null
          member_count?: number | null
          min_rating_score_id?: string | null
          name: string
          neighborhoods?: string[] | null
          network_type_id: string
          reference_location?: string | null
          require_certified_rating?: boolean
          skill_level?: Database["public"]["Enums"]["skill_level"] | null
          sport_id?: string | null
          updated_at?: string | null
          zone?: string | null
        }
        Update: {
          archived_at?: string | null
          certification_notes?: string | null
          certified_at?: string | null
          certified_by?: string | null
          conversation_id?: string | null
          cover_image_url?: string | null
          created_at?: string | null
          created_by?: string
          description?: string | null
          id?: string
          invite_code?: string | null
          is_certified?: boolean | null
          is_private?: boolean | null
          market_id?: string | null
          max_members?: number | null
          member_count?: number | null
          min_rating_score_id?: string | null
          name?: string
          neighborhoods?: string[] | null
          network_type_id?: string
          reference_location?: string | null
          require_certified_rating?: boolean
          skill_level?: Database["public"]["Enums"]["skill_level"] | null
          sport_id?: string | null
          updated_at?: string | null
          zone?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "network_certified_by_fkey"
            columns: ["certified_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "conversation"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_market_id_fkey"
            columns: ["market_id"]
            isOneToOne: false
            referencedRelation: "market"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_min_rating_score_id_fkey"
            columns: ["min_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_network_type_id_fkey"
            columns: ["network_type_id"]
            isOneToOne: false
            referencedRelation: "network_type"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      network_activity: {
        Row: {
          activity_type: string
          actor_id: string | null
          created_at: string
          id: string
          metadata: Json | null
          network_id: string
          target_id: string | null
        }
        Insert: {
          activity_type: string
          actor_id?: string | null
          created_at?: string
          id?: string
          metadata?: Json | null
          network_id: string
          target_id?: string | null
        }
        Update: {
          activity_type?: string
          actor_id?: string | null
          created_at?: string
          id?: string
          metadata?: Json | null
          network_id?: string
          target_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "network_activity_actor_id_fkey"
            columns: ["actor_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_activity_network_id_fkey"
            columns: ["network_id"]
            isOneToOne: false
            referencedRelation: "network"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_activity_target_id_fkey"
            columns: ["target_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      network_favorite_facility: {
        Row: {
          created_at: string
          display_order: number
          facility_id: string
          id: string
          network_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          display_order?: number
          facility_id: string
          id?: string
          network_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          display_order?: number
          facility_id?: string
          id?: string
          network_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "network_favorite_facility_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_favorite_facility_network_id_fkey"
            columns: ["network_id"]
            isOneToOne: false
            referencedRelation: "network"
            referencedColumns: ["id"]
          },
        ]
      }
      network_member: {
        Row: {
          added_by: string | null
          created_at: string | null
          id: string
          joined_at: string | null
          network_id: string
          player_id: string
          request_type:
            | Database["public"]["Enums"]["network_member_request_type"]
            | null
          role: Database["public"]["Enums"]["network_member_role_enum"] | null
          status: Database["public"]["Enums"]["network_member_status"] | null
          updated_at: string | null
        }
        Insert: {
          added_by?: string | null
          created_at?: string | null
          id?: string
          joined_at?: string | null
          network_id: string
          player_id: string
          request_type?:
            | Database["public"]["Enums"]["network_member_request_type"]
            | null
          role?: Database["public"]["Enums"]["network_member_role_enum"] | null
          status?: Database["public"]["Enums"]["network_member_status"] | null
          updated_at?: string | null
        }
        Update: {
          added_by?: string | null
          created_at?: string | null
          id?: string
          joined_at?: string | null
          network_id?: string
          player_id?: string
          request_type?:
            | Database["public"]["Enums"]["network_member_request_type"]
            | null
          role?: Database["public"]["Enums"]["network_member_role_enum"] | null
          status?: Database["public"]["Enums"]["network_member_status"] | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "network_member_added_by_fkey"
            columns: ["added_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_member_network_id_fkey"
            columns: ["network_id"]
            isOneToOne: false
            referencedRelation: "network"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "network_member_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      network_type: {
        Row: {
          created_at: string | null
          description: string | null
          display_name: string
          id: string
          is_active: boolean | null
          name: string
        }
        Insert: {
          created_at?: string | null
          description?: string | null
          display_name: string
          id?: string
          is_active?: boolean | null
          name: string
        }
        Update: {
          created_at?: string | null
          description?: string | null
          display_name?: string
          id?: string
          is_active?: boolean | null
          name?: string
        }
        Relationships: []
      }
      notification: {
        Row: {
          body: string | null
          created_at: string
          expires_at: string | null
          id: string
          organization_id: string | null
          payload: Json | null
          priority:
            | Database["public"]["Enums"]["notification_priority_enum"]
            | null
          read_at: string | null
          scheduled_at: string | null
          target_id: string | null
          title: string
          type: Database["public"]["Enums"]["notification_type_enum"]
          updated_at: string
          user_id: string
        }
        Insert: {
          body?: string | null
          created_at?: string
          expires_at?: string | null
          id?: string
          organization_id?: string | null
          payload?: Json | null
          priority?:
            | Database["public"]["Enums"]["notification_priority_enum"]
            | null
          read_at?: string | null
          scheduled_at?: string | null
          target_id?: string | null
          title: string
          type: Database["public"]["Enums"]["notification_type_enum"]
          updated_at?: string
          user_id: string
        }
        Update: {
          body?: string | null
          created_at?: string
          expires_at?: string | null
          id?: string
          organization_id?: string | null
          payload?: Json | null
          priority?:
            | Database["public"]["Enums"]["notification_priority_enum"]
            | null
          read_at?: string | null
          scheduled_at?: string | null
          target_id?: string | null
          title?: string
          type?: Database["public"]["Enums"]["notification_type_enum"]
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "notification_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      notification_email_throttle: {
        Row: {
          last_sent_at: string
          scope_key: string
          user_id: string
        }
        Insert: {
          last_sent_at?: string
          scope_key: string
          user_id: string
        }
        Update: {
          last_sent_at?: string
          scope_key?: string
          user_id?: string
        }
        Relationships: []
      }
      notification_preference: {
        Row: {
          channel: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at: string
          enabled: boolean
          id: string
          notification_type: Database["public"]["Enums"]["notification_type_enum"]
          updated_at: string
          user_id: string
        }
        Insert: {
          channel: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at?: string
          enabled?: boolean
          id?: string
          notification_type: Database["public"]["Enums"]["notification_type_enum"]
          updated_at?: string
          user_id: string
        }
        Update: {
          channel?: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at?: string
          enabled?: boolean
          id?: string
          notification_type?: Database["public"]["Enums"]["notification_type_enum"]
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "notification_preference_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      onboarding_analytics: {
        Row: {
          completed: boolean | null
          created_at: string
          entered_at: string
          exited_at: string | null
          id: string
          metadata: Json | null
          player_id: string
          screen_name: string
          session_id: string | null
          time_spent_seconds: number | null
        }
        Insert: {
          completed?: boolean | null
          created_at?: string
          entered_at?: string
          exited_at?: string | null
          id?: string
          metadata?: Json | null
          player_id: string
          screen_name: string
          session_id?: string | null
          time_spent_seconds?: number | null
        }
        Update: {
          completed?: boolean | null
          created_at?: string
          entered_at?: string
          exited_at?: string | null
          id?: string
          metadata?: Json | null
          player_id?: string
          screen_name?: string
          session_id?: string | null
          time_spent_seconds?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "onboarding_analytics_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      organization: {
        Row: {
          address: string | null
          city: string | null
          country: Database["public"]["Enums"]["country_enum"] | null
          created_at: string
          data_provider_id: string | null
          description: string | null
          email: string | null
          id: string
          is_active: boolean
          name: string
          nature: Database["public"]["Enums"]["organization_nature_enum"]
          owner_id: string | null
          phone: string | null
          postal_code: string | null
          slug: string
          type: Database["public"]["Enums"]["organization_type_enum"] | null
          updated_at: string
          website: string | null
        }
        Insert: {
          address?: string | null
          city?: string | null
          country?: Database["public"]["Enums"]["country_enum"] | null
          created_at?: string
          data_provider_id?: string | null
          description?: string | null
          email?: string | null
          id?: string
          is_active?: boolean
          name: string
          nature: Database["public"]["Enums"]["organization_nature_enum"]
          owner_id?: string | null
          phone?: string | null
          postal_code?: string | null
          slug: string
          type?: Database["public"]["Enums"]["organization_type_enum"] | null
          updated_at?: string
          website?: string | null
        }
        Update: {
          address?: string | null
          city?: string | null
          country?: Database["public"]["Enums"]["country_enum"] | null
          created_at?: string
          data_provider_id?: string | null
          description?: string | null
          email?: string | null
          id?: string
          is_active?: boolean
          name?: string
          nature?: Database["public"]["Enums"]["organization_nature_enum"]
          owner_id?: string | null
          phone?: string | null
          postal_code?: string | null
          slug?: string
          type?: Database["public"]["Enums"]["organization_type_enum"] | null
          updated_at?: string
          website?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "organization_data_provider_id_fkey"
            columns: ["data_provider_id"]
            isOneToOne: false
            referencedRelation: "data_provider"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "organization_owner_id_fkey"
            columns: ["owner_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      organization_member: {
        Row: {
          id: string
          invited_by: string | null
          joined_at: string
          left_at: string | null
          organization_id: string
          permissions: Json | null
          role: Database["public"]["Enums"]["member_role"]
          user_id: string
        }
        Insert: {
          id?: string
          invited_by?: string | null
          joined_at?: string
          left_at?: string | null
          organization_id: string
          permissions?: Json | null
          role?: Database["public"]["Enums"]["member_role"]
          user_id: string
        }
        Update: {
          id?: string
          invited_by?: string | null
          joined_at?: string
          left_at?: string | null
          organization_id?: string
          permissions?: Json | null
          role?: Database["public"]["Enums"]["member_role"]
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "organization_member_invited_by_fkey"
            columns: ["invited_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "organization_member_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "organization_member_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      organization_notification_preference: {
        Row: {
          channel: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at: string
          enabled: boolean
          id: string
          notification_type: Database["public"]["Enums"]["notification_type_enum"]
          organization_id: string
          recipient_roles: Database["public"]["Enums"]["role_enum"][] | null
          updated_at: string
        }
        Insert: {
          channel: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at?: string
          enabled?: boolean
          id?: string
          notification_type: Database["public"]["Enums"]["notification_type_enum"]
          organization_id: string
          recipient_roles?: Database["public"]["Enums"]["role_enum"][] | null
          updated_at?: string
        }
        Update: {
          channel?: Database["public"]["Enums"]["delivery_channel_enum"]
          created_at?: string
          enabled?: boolean
          id?: string
          notification_type?: Database["public"]["Enums"]["notification_type_enum"]
          organization_id?: string
          recipient_roles?: Database["public"]["Enums"]["role_enum"][] | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "organization_notification_preference_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
        ]
      }
      organization_notification_recipient: {
        Row: {
          created_at: string
          enabled: boolean
          id: string
          notification_type: Database["public"]["Enums"]["notification_type_enum"]
          organization_id: string
          updated_at: string
          user_id: string
        }
        Insert: {
          created_at?: string
          enabled?: boolean
          id?: string
          notification_type: Database["public"]["Enums"]["notification_type_enum"]
          organization_id: string
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          enabled?: boolean
          id?: string
          notification_type?: Database["public"]["Enums"]["notification_type_enum"]
          organization_id?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "organization_notification_recipient_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "organization_notification_recipient_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      organization_player_block: {
        Row: {
          blocked_by: string | null
          blocked_until: string | null
          created_at: string | null
          id: string
          is_active: boolean | null
          organization_id: string
          player_id: string
          reason: string | null
        }
        Insert: {
          blocked_by?: string | null
          blocked_until?: string | null
          created_at?: string | null
          id?: string
          is_active?: boolean | null
          organization_id: string
          player_id: string
          reason?: string | null
        }
        Update: {
          blocked_by?: string | null
          blocked_until?: string | null
          created_at?: string | null
          id?: string
          is_active?: boolean | null
          organization_id?: string
          player_id?: string
          reason?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "organization_player_block_blocked_by_fkey"
            columns: ["blocked_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "organization_player_block_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "organization_player_block_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      organization_settings: {
        Row: {
          allow_same_day_booking: boolean | null
          approval_timeout_hours: number | null
          created_at: string | null
          id: string
          max_advance_booking_days: number | null
          min_booking_notice_hours: number | null
          organization_id: string
          require_booking_approval: boolean | null
          slot_duration_minutes: number | null
          updated_at: string | null
        }
        Insert: {
          allow_same_day_booking?: boolean | null
          approval_timeout_hours?: number | null
          created_at?: string | null
          id?: string
          max_advance_booking_days?: number | null
          min_booking_notice_hours?: number | null
          organization_id: string
          require_booking_approval?: boolean | null
          slot_duration_minutes?: number | null
          updated_at?: string | null
        }
        Update: {
          allow_same_day_booking?: boolean | null
          approval_timeout_hours?: number | null
          created_at?: string | null
          id?: string
          max_advance_booking_days?: number | null
          min_booking_notice_hours?: number | null
          organization_id?: string
          require_booking_approval?: boolean | null
          slot_duration_minutes?: number | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "organization_settings_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: true
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
        ]
      }
      organization_stripe_account: {
        Row: {
          charges_enabled: boolean | null
          created_at: string | null
          default_currency: string | null
          id: string
          onboarding_complete: boolean | null
          organization_id: string
          payouts_enabled: boolean | null
          stripe_account_id: string
          stripe_account_type: string | null
          updated_at: string | null
        }
        Insert: {
          charges_enabled?: boolean | null
          created_at?: string | null
          default_currency?: string | null
          id?: string
          onboarding_complete?: boolean | null
          organization_id: string
          payouts_enabled?: boolean | null
          stripe_account_id: string
          stripe_account_type?: string | null
          updated_at?: string | null
        }
        Update: {
          charges_enabled?: boolean | null
          created_at?: string | null
          default_currency?: string | null
          id?: string
          onboarding_complete?: boolean | null
          organization_id?: string
          payouts_enabled?: boolean | null
          stripe_account_id?: string
          stripe_account_type?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "organization_stripe_account_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: true
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
        ]
      }
      organizer_demo_request: {
        Row: {
          city: string | null
          contact_consent: boolean
          created_at: string
          current_tools: string | null
          email: string
          email_normalized: string | null
          formats: string[]
          full_name: string
          id: string
          ip_address: string | null
          locale: string | null
          message: string | null
          organization: string | null
          organizer_type: string
          paid_events: string | null
          phone: string | null
          player_count: string | null
          referrer_host: string | null
          source: string | null
          sports: string[]
          status: string
          user_agent: string | null
          utm: Json | null
        }
        Insert: {
          city?: string | null
          contact_consent: boolean
          created_at?: string
          current_tools?: string | null
          email: string
          email_normalized?: never
          formats?: string[]
          full_name: string
          id?: string
          ip_address?: string | null
          locale?: string | null
          message?: string | null
          organization?: string | null
          organizer_type: string
          paid_events?: string | null
          phone?: string | null
          player_count?: string | null
          referrer_host?: string | null
          source?: string | null
          sports?: string[]
          status?: string
          user_agent?: string | null
          utm?: Json | null
        }
        Update: {
          city?: string | null
          contact_consent?: boolean
          created_at?: string
          current_tools?: string | null
          email?: string
          email_normalized?: never
          formats?: string[]
          full_name?: string
          id?: string
          ip_address?: string | null
          locale?: string | null
          message?: string | null
          organization?: string | null
          organizer_type?: string
          paid_events?: string | null
          phone?: string | null
          player_count?: string | null
          referrer_host?: string | null
          source?: string | null
          sports?: string[]
          status?: string
          user_agent?: string | null
          utm?: Json | null
        }
        Relationships: []
      }
      organizer_fee_override: {
        Row: {
          cap_cents: number | null
          created_at: string
          flat_cents: number | null
          note: string | null
          organizer_id: string
          pct_bps: number | null
          updated_at: string
        }
        Insert: {
          cap_cents?: number | null
          created_at?: string
          flat_cents?: number | null
          note?: string | null
          organizer_id: string
          pct_bps?: number | null
          updated_at?: string
        }
        Update: {
          cap_cents?: number | null
          created_at?: string
          flat_cents?: number | null
          note?: string | null
          organizer_id?: string
          pct_bps?: number | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "organizer_fee_override_organizer_id_fkey"
            columns: ["organizer_id"]
            isOneToOne: true
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      peer_rating_request: {
        Row: {
          assigned_rating_score_id: string | null
          created_at: string
          evaluator_id: string
          expires_at: string
          id: string
          message: string | null
          rating_system_id: string
          requester_id: string
          responded_at: string | null
          response_message: string | null
          status: Database["public"]["Enums"]["rating_request_status_enum"]
          updated_at: string
        }
        Insert: {
          assigned_rating_score_id?: string | null
          created_at?: string
          evaluator_id: string
          expires_at: string
          id?: string
          message?: string | null
          rating_system_id: string
          requester_id: string
          responded_at?: string | null
          response_message?: string | null
          status?: Database["public"]["Enums"]["rating_request_status_enum"]
          updated_at?: string
        }
        Update: {
          assigned_rating_score_id?: string | null
          created_at?: string
          evaluator_id?: string
          expires_at?: string
          id?: string
          message?: string | null
          rating_system_id?: string
          requester_id?: string
          responded_at?: string | null
          response_message?: string | null
          status?: Database["public"]["Enums"]["rating_request_status_enum"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "peer_rating_request_evaluator_id_fkey"
            columns: ["evaluator_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peer_rating_request_requester_id_fkey"
            columns: ["requester_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peer_rating_requests_assigned_rating_score_id_fkey"
            columns: ["assigned_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peer_rating_requests_rating_system_id_fkey"
            columns: ["rating_system_id"]
            isOneToOne: false
            referencedRelation: "rating_system"
            referencedColumns: ["id"]
          },
        ]
      }
      platform_service_fee_default: {
        Row: {
          cap_cents: number
          flat_cents: number
          id: boolean
          pct_bps: number
          updated_at: string
        }
        Insert: {
          cap_cents?: number
          flat_cents?: number
          id?: boolean
          pct_bps?: number
          updated_at?: string
        }
        Update: {
          cap_cents?: number
          flat_cents?: number
          id?: boolean
          pct_bps?: number
          updated_at?: string
        }
        Relationships: []
      }
      play_attribute: {
        Row: {
          category: string | null
          created_at: string | null
          description: string | null
          id: string
          is_active: boolean
          name: string
          sport_id: string | null
          updated_at: string | null
        }
        Insert: {
          category?: string | null
          created_at?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          name: string
          sport_id?: string | null
          updated_at?: string | null
        }
        Update: {
          category?: string | null
          created_at?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          name?: string
          sport_id?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "play_attributes_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      play_style: {
        Row: {
          created_at: string | null
          description: string | null
          id: string
          is_active: boolean
          name: string
          sport_id: string
          updated_at: string | null
        }
        Insert: {
          created_at?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          name: string
          sport_id: string
          updated_at?: string | null
        }
        Update: {
          created_at?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          name?: string
          sport_id?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "play_styles_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      player: {
        Row: {
          address: string | null
          certified_organizer_at: string | null
          certified_organizer_by: string | null
          certified_organizer_notes: string | null
          chat_rules_agreed_at: string | null
          city: string | null
          country: string | null
          created_at: string | null
          expo_push_token: string | null
          gender: Database["public"]["Enums"]["gender_enum"] | null
          id: string
          is_certified_organizer: boolean
          last_seen_at: string | null
          latitude: number | null
          location: unknown
          longitude: number | null
          market_id: string | null
          max_travel_distance: number | null
          notification_match_requests: boolean | null
          notification_messages: boolean | null
          notification_reminders: boolean | null
          notifications_seen_at: string
          playing_hand: Database["public"]["Enums"]["playing_hand"] | null
          postal_code: string | null
          privacy_show_age: boolean | null
          privacy_show_availability: boolean | null
          privacy_show_location: boolean | null
          privacy_show_stats: boolean | null
          province: string | null
          push_notifications_enabled: boolean | null
          reputation_score: number
          timezone: string | null
          updated_at: string | null
        }
        Insert: {
          address?: string | null
          certified_organizer_at?: string | null
          certified_organizer_by?: string | null
          certified_organizer_notes?: string | null
          chat_rules_agreed_at?: string | null
          city?: string | null
          country?: string | null
          created_at?: string | null
          expo_push_token?: string | null
          gender?: Database["public"]["Enums"]["gender_enum"] | null
          id: string
          is_certified_organizer?: boolean
          last_seen_at?: string | null
          latitude?: number | null
          location?: unknown
          longitude?: number | null
          market_id?: string | null
          max_travel_distance?: number | null
          notification_match_requests?: boolean | null
          notification_messages?: boolean | null
          notification_reminders?: boolean | null
          notifications_seen_at?: string
          playing_hand?: Database["public"]["Enums"]["playing_hand"] | null
          postal_code?: string | null
          privacy_show_age?: boolean | null
          privacy_show_availability?: boolean | null
          privacy_show_location?: boolean | null
          privacy_show_stats?: boolean | null
          province?: string | null
          push_notifications_enabled?: boolean | null
          reputation_score?: number
          timezone?: string | null
          updated_at?: string | null
        }
        Update: {
          address?: string | null
          certified_organizer_at?: string | null
          certified_organizer_by?: string | null
          certified_organizer_notes?: string | null
          chat_rules_agreed_at?: string | null
          city?: string | null
          country?: string | null
          created_at?: string | null
          expo_push_token?: string | null
          gender?: Database["public"]["Enums"]["gender_enum"] | null
          id?: string
          is_certified_organizer?: boolean
          last_seen_at?: string | null
          latitude?: number | null
          location?: unknown
          longitude?: number | null
          market_id?: string | null
          max_travel_distance?: number | null
          notification_match_requests?: boolean | null
          notification_messages?: boolean | null
          notification_reminders?: boolean | null
          notifications_seen_at?: string
          playing_hand?: Database["public"]["Enums"]["playing_hand"] | null
          postal_code?: string | null
          privacy_show_age?: boolean | null
          privacy_show_availability?: boolean | null
          privacy_show_location?: boolean | null
          privacy_show_stats?: boolean | null
          province?: string | null
          push_notifications_enabled?: boolean | null
          reputation_score?: number
          timezone?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "player_id_fkey"
            columns: ["id"]
            isOneToOne: true
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_market_id_fkey"
            columns: ["market_id"]
            isOneToOne: false
            referencedRelation: "market"
            referencedColumns: ["id"]
          },
        ]
      }
      player_availability: {
        Row: {
          created_at: string
          day: Database["public"]["Enums"]["day_enum"]
          hour_of_day: number
          id: string
          is_active: boolean
          last_confirmed_at: string | null
          player_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          day: Database["public"]["Enums"]["day_enum"]
          hour_of_day: number
          id?: string
          is_active?: boolean
          last_confirmed_at?: string | null
          player_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          day?: Database["public"]["Enums"]["day_enum"]
          hour_of_day?: number
          id?: string
          is_active?: boolean
          last_confirmed_at?: string | null
          player_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_availability_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_ban: {
        Row: {
          ban_type: Database["public"]["Enums"]["ban_type_enum"]
          banned_at: string
          banned_by_admin_id: string | null
          created_at: string
          enforced: boolean
          expires_at: string | null
          games_cancelled: number
          games_left: number
          hidden_sport_ids: string[]
          id: string
          is_active: boolean
          lift_reason: string | null
          lifted_at: string | null
          lifted_by_admin_id: string | null
          notes: string | null
          player_id: string
          player_message: string | null
          reason: string
          reason_code: string | null
          updated_at: string
        }
        Insert: {
          ban_type?: Database["public"]["Enums"]["ban_type_enum"]
          banned_at?: string
          banned_by_admin_id?: string | null
          created_at?: string
          enforced?: boolean
          expires_at?: string | null
          games_cancelled?: number
          games_left?: number
          hidden_sport_ids?: string[]
          id?: string
          is_active?: boolean
          lift_reason?: string | null
          lifted_at?: string | null
          lifted_by_admin_id?: string | null
          notes?: string | null
          player_id: string
          player_message?: string | null
          reason: string
          reason_code?: string | null
          updated_at?: string
        }
        Update: {
          ban_type?: Database["public"]["Enums"]["ban_type_enum"]
          banned_at?: string
          banned_by_admin_id?: string | null
          created_at?: string
          enforced?: boolean
          expires_at?: string | null
          games_cancelled?: number
          games_left?: number
          hidden_sport_ids?: string[]
          id?: string
          is_active?: boolean
          lift_reason?: string | null
          lifted_at?: string | null
          lifted_by_admin_id?: string | null
          notes?: string | null
          player_id?: string
          player_message?: string | null
          reason?: string
          reason_code?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_ban_banned_by_admin_id_fkey"
            columns: ["banned_by_admin_id"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_ban_lifted_by_admin_id_fkey"
            columns: ["lifted_by_admin_id"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_ban_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_block: {
        Row: {
          blocked_player_id: string
          created_at: string | null
          id: string
          player_id: string
        }
        Insert: {
          blocked_player_id: string
          created_at?: string | null
          id?: string
          player_id: string
        }
        Update: {
          blocked_player_id?: string
          created_at?: string | null
          id?: string
          player_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_block_blocked_player_id_fkey"
            columns: ["blocked_player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_block_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_check_in_preferences: {
        Row: {
          auto_create_matches: boolean
          auto_invite_players: boolean
          availability_covered_through: string | null
          last_frequency_goal: number | null
          player_id: string
          updated_at: string
        }
        Insert: {
          auto_create_matches?: boolean
          auto_invite_players?: boolean
          availability_covered_through?: string | null
          last_frequency_goal?: number | null
          player_id: string
          updated_at?: string
        }
        Update: {
          auto_create_matches?: boolean
          auto_invite_players?: boolean
          availability_covered_through?: string | null
          last_frequency_goal?: number | null
          player_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_check_in_preferences_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: true
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_consent: {
        Row: {
          accepted_at: string
          created_at: string
          id: string
          player_id: string
          policy_type: string
          updated_at: string
          version: number
        }
        Insert: {
          accepted_at?: string
          created_at?: string
          id?: string
          player_id: string
          policy_type: string
          updated_at?: string
          version: number
        }
        Update: {
          accepted_at?: string
          created_at?: string
          id?: string
          player_id?: string
          policy_type?: string
          updated_at?: string
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "player_consent_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      player_credit: {
        Row: {
          amount_cents: number
          currency: string
          expires_at: string | null
          granted_at: string
          id: string
          player_id: string
          source: string
        }
        Insert: {
          amount_cents: number
          currency?: string
          expires_at?: string | null
          granted_at?: string
          id?: string
          player_id: string
          source: string
        }
        Update: {
          amount_cents?: number
          currency?: string
          expires_at?: string | null
          granted_at?: string
          id?: string
          player_id?: string
          source?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_credit_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      player_credit_redemption: {
        Row: {
          amount_cents: number
          created_at: string
          credit_id: string
          id: string
          payment_id: string
          status: string
          updated_at: string
        }
        Insert: {
          amount_cents: number
          created_at?: string
          credit_id: string
          id?: string
          payment_id: string
          status?: string
          updated_at?: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          credit_id?: string
          id?: string
          payment_id?: string
          status?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_credit_redemption_credit_id_fkey"
            columns: ["credit_id"]
            isOneToOne: false
            referencedRelation: "player_credit"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_credit_redemption_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "lt_registration_payment"
            referencedColumns: ["id"]
          },
        ]
      }
      player_favorite: {
        Row: {
          created_at: string | null
          favorite_player_id: string
          id: string
          player_id: string
        }
        Insert: {
          created_at?: string | null
          favorite_player_id: string
          id?: string
          player_id: string
        }
        Update: {
          created_at?: string | null
          favorite_player_id?: string
          id?: string
          player_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_favorite_favorite_player_id_fkey"
            columns: ["favorite_player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_favorite_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_favorite_facility: {
        Row: {
          created_at: string
          display_order: number
          facility_id: string
          id: string
          player_id: string
          sport_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          display_order?: number
          facility_id: string
          id?: string
          player_id: string
          sport_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          display_order?: number
          facility_id?: string
          id?: string
          player_id?: string
          sport_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_favorite_facility_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_favorite_facility_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_favorite_facility_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      player_interest: {
        Row: {
          created_at: string | null
          email: string
          favorite_pickleball_facility_custom: string | null
          favorite_pickleball_facility_id: string | null
          favorite_tennis_facility_custom: string | null
          favorite_tennis_facility_id: string | null
          first_name: string
          id: number
          ip_address: string | null
          last_name: string
          location: string | null
          pickleball_rating_score_id: string | null
          plays_pickleball: boolean
          plays_tennis: boolean
          postal_code: string
          tennis_rating_score_id: string | null
          weekly_availability: Json
        }
        Insert: {
          created_at?: string | null
          email: string
          favorite_pickleball_facility_custom?: string | null
          favorite_pickleball_facility_id?: string | null
          favorite_tennis_facility_custom?: string | null
          favorite_tennis_facility_id?: string | null
          first_name: string
          id?: never
          ip_address?: string | null
          last_name: string
          location?: string | null
          pickleball_rating_score_id?: string | null
          plays_pickleball?: boolean
          plays_tennis?: boolean
          postal_code: string
          tennis_rating_score_id?: string | null
          weekly_availability?: Json
        }
        Update: {
          created_at?: string | null
          email?: string
          favorite_pickleball_facility_custom?: string | null
          favorite_pickleball_facility_id?: string | null
          favorite_tennis_facility_custom?: string | null
          favorite_tennis_facility_id?: string | null
          first_name?: string
          id?: never
          ip_address?: string | null
          last_name?: string
          location?: string | null
          pickleball_rating_score_id?: string | null
          plays_pickleball?: boolean
          plays_tennis?: boolean
          postal_code?: string
          tennis_rating_score_id?: string | null
          weekly_availability?: Json
        }
        Relationships: [
          {
            foreignKeyName: "player_interest_favorite_pickleball_facility_id_fkey"
            columns: ["favorite_pickleball_facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_interest_favorite_tennis_facility_id_fkey"
            columns: ["favorite_tennis_facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_interest_pickleball_rating_score_id_fkey"
            columns: ["pickleball_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_interest_tennis_rating_score_id_fkey"
            columns: ["tennis_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
        ]
      }
      player_private: {
        Row: {
          certified_organizer_notes: string | null
          expo_push_token: string | null
          player_id: string
          updated_at: string
        }
        Insert: {
          certified_organizer_notes?: string | null
          expo_push_token?: string | null
          player_id: string
          updated_at?: string
        }
        Update: {
          certified_organizer_notes?: string | null
          expo_push_token?: string | null
          player_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_private_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: true
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_push_device: {
        Row: {
          player_id: string
          push_token: string
          registered_at: string
          session_id: string | null
        }
        Insert: {
          player_id: string
          push_token: string
          registered_at?: string
          session_id?: string | null
        }
        Update: {
          player_id?: string
          push_token?: string
          registered_at?: string
          session_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "player_push_device_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_rating_history: {
        Row: {
          admin_clear_reason: string | null
          admin_cleared_at: string | null
          admin_cleared_by: string | null
          id: number
          player_id: string
          rating_score_id: string | null
          rating_value: number | null
          recorded_at: string
          sport_id: string
        }
        Insert: {
          admin_clear_reason?: string | null
          admin_cleared_at?: string | null
          admin_cleared_by?: string | null
          id?: never
          player_id: string
          rating_score_id?: string | null
          rating_value?: number | null
          recorded_at?: string
          sport_id: string
        }
        Update: {
          admin_clear_reason?: string | null
          admin_cleared_at?: string | null
          admin_cleared_by?: string | null
          id?: never
          player_id?: string
          rating_score_id?: string | null
          rating_value?: number | null
          recorded_at?: string
          sport_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_rating_history_admin_cleared_by_fkey"
            columns: ["admin_cleared_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_rating_history_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_rating_history_rating_score_id_fkey"
            columns: ["rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_rating_history_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      player_rating_score: {
        Row: {
          approved_proofs_count: number
          assigned_at: string
          badge_status: Database["public"]["Enums"]["badge_status_enum"]
          certified_at: string | null
          certified_via:
            | Database["public"]["Enums"]["rating_certification_method_enum"]
            | null
          created_at: string
          evaluations_count: number
          expires_at: string | null
          external_rating_score_id: string | null
          id: string
          is_certified: boolean
          last_evaluated_at: string | null
          level_changed_at: string | null
          notes: string | null
          peer_evaluation_average: number | null
          peer_evaluation_count: number
          player_id: string
          previous_rating_score_id: string | null
          rating_score_id: string
          referrals_count: number
          source: string | null
          updated_at: string
        }
        Insert: {
          approved_proofs_count?: number
          assigned_at?: string
          badge_status?: Database["public"]["Enums"]["badge_status_enum"]
          certified_at?: string | null
          certified_via?:
            | Database["public"]["Enums"]["rating_certification_method_enum"]
            | null
          created_at?: string
          evaluations_count?: number
          expires_at?: string | null
          external_rating_score_id?: string | null
          id?: string
          is_certified?: boolean
          last_evaluated_at?: string | null
          level_changed_at?: string | null
          notes?: string | null
          peer_evaluation_average?: number | null
          peer_evaluation_count?: number
          player_id: string
          previous_rating_score_id?: string | null
          rating_score_id: string
          referrals_count?: number
          source?: string | null
          updated_at?: string
        }
        Update: {
          approved_proofs_count?: number
          assigned_at?: string
          badge_status?: Database["public"]["Enums"]["badge_status_enum"]
          certified_at?: string | null
          certified_via?:
            | Database["public"]["Enums"]["rating_certification_method_enum"]
            | null
          created_at?: string
          evaluations_count?: number
          expires_at?: string | null
          external_rating_score_id?: string | null
          id?: string
          is_certified?: boolean
          last_evaluated_at?: string | null
          level_changed_at?: string | null
          notes?: string | null
          peer_evaluation_average?: number | null
          peer_evaluation_count?: number
          player_id?: string
          previous_rating_score_id?: string | null
          rating_score_id?: string
          referrals_count?: number
          source?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_rating_score_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_rating_score_previous_rating_score_id_fkey"
            columns: ["previous_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_rating_scores_external_rating_score_id_fkey"
            columns: ["external_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_rating_scores_rating_score_id_fkey"
            columns: ["rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
        ]
      }
      player_report: {
        Row: {
          action_taken: string | null
          admin_notes: string | null
          created_at: string
          description: string | null
          evidence_urls: string[] | null
          id: string
          match_report_id: string | null
          priority: string | null
          related_match_id: string | null
          report_type: Database["public"]["Enums"]["report_type_enum"]
          reported_player_id: string
          reporter_id: string
          resulting_ban_id: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          status: Database["public"]["Enums"]["report_status_enum"]
          updated_at: string
        }
        Insert: {
          action_taken?: string | null
          admin_notes?: string | null
          created_at?: string
          description?: string | null
          evidence_urls?: string[] | null
          id?: string
          match_report_id?: string | null
          priority?: string | null
          related_match_id?: string | null
          report_type: Database["public"]["Enums"]["report_type_enum"]
          reported_player_id: string
          reporter_id: string
          resulting_ban_id?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["report_status_enum"]
          updated_at?: string
        }
        Update: {
          action_taken?: string | null
          admin_notes?: string | null
          created_at?: string
          description?: string | null
          evidence_urls?: string[] | null
          id?: string
          match_report_id?: string | null
          priority?: string | null
          related_match_id?: string | null
          report_type?: Database["public"]["Enums"]["report_type_enum"]
          reported_player_id?: string
          reporter_id?: string
          resulting_ban_id?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["report_status_enum"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_report_match_report_id_fkey"
            columns: ["match_report_id"]
            isOneToOne: true
            referencedRelation: "match_report"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_report_related_match_id_fkey"
            columns: ["related_match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_report_related_match_id_fkey"
            columns: ["related_match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "player_report_reported_player_id_fkey"
            columns: ["reported_player_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_report_reporter_id_fkey"
            columns: ["reporter_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_report_resulting_ban_id_fkey"
            columns: ["resulting_ban_id"]
            isOneToOne: false
            referencedRelation: "player_ban"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_report_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
        ]
      }
      player_reputation: {
        Row: {
          calculated_at: string
          created_at: string
          is_public: boolean
          last_decay_calculation: string | null
          matches_completed: number
          negative_events: number
          player_id: string
          positive_events: number
          reputation_score: number
          reputation_tier: Database["public"]["Enums"]["reputation_tier"]
          total_events: number
          updated_at: string
        }
        Insert: {
          calculated_at?: string
          created_at?: string
          is_public?: boolean
          last_decay_calculation?: string | null
          matches_completed?: number
          negative_events?: number
          player_id: string
          positive_events?: number
          reputation_score?: number
          reputation_tier?: Database["public"]["Enums"]["reputation_tier"]
          total_events?: number
          updated_at?: string
        }
        Update: {
          calculated_at?: string
          created_at?: string
          is_public?: boolean
          last_decay_calculation?: string | null
          matches_completed?: number
          negative_events?: number
          player_id?: string
          positive_events?: number
          reputation_score?: number
          reputation_tier?: Database["public"]["Enums"]["reputation_tier"]
          total_events?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_reputation_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: true
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_review_prompt: {
        Row: {
          id: number
          player_id: string
          shown_at: string
          trigger_name: string
        }
        Insert: {
          id?: never
          player_id: string
          shown_at?: string
          trigger_name: string
        }
        Update: {
          id?: never
          player_id?: string
          shown_at?: string
          trigger_name?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_review_prompt_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_sms_consent: {
        Row: {
          created_at: string
          granted_at: string
          id: string
          phone: string
          player_id: string
          source: string
          wording_version: number
        }
        Insert: {
          created_at?: string
          granted_at?: string
          id?: string
          phone: string
          player_id: string
          source: string
          wording_version: number
        }
        Update: {
          created_at?: string
          granted_at?: string
          id?: string
          phone?: string
          player_id?: string
          source?: string
          wording_version?: number
        }
        Relationships: [
          {
            foreignKeyName: "player_sms_consent_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      player_sport: {
        Row: {
          active_rating_score_id: string | null
          created_at: string | null
          id: string
          is_active: boolean | null
          is_primary: boolean | null
          player_id: string
          preferred_court: string | null
          preferred_facility_id: string | null
          preferred_match_duration:
            | Database["public"]["Enums"]["match_duration_enum"]
            | null
          preferred_match_type:
            | Database["public"]["Enums"]["match_type_enum"]
            | null
          preferred_play_attributes:
            | Database["public"]["Enums"]["play_attribute_enum"][]
            | null
          preferred_play_style:
            | Database["public"]["Enums"]["play_style_enum"]
            | null
          sport_id: string
          updated_at: string | null
        }
        Insert: {
          active_rating_score_id?: string | null
          created_at?: string | null
          id?: string
          is_active?: boolean | null
          is_primary?: boolean | null
          player_id: string
          preferred_court?: string | null
          preferred_facility_id?: string | null
          preferred_match_duration?:
            | Database["public"]["Enums"]["match_duration_enum"]
            | null
          preferred_match_type?:
            | Database["public"]["Enums"]["match_type_enum"]
            | null
          preferred_play_attributes?:
            | Database["public"]["Enums"]["play_attribute_enum"][]
            | null
          preferred_play_style?:
            | Database["public"]["Enums"]["play_style_enum"]
            | null
          sport_id: string
          updated_at?: string | null
        }
        Update: {
          active_rating_score_id?: string | null
          created_at?: string | null
          id?: string
          is_active?: boolean | null
          is_primary?: boolean | null
          player_id?: string
          preferred_court?: string | null
          preferred_facility_id?: string | null
          preferred_match_duration?:
            | Database["public"]["Enums"]["match_duration_enum"]
            | null
          preferred_match_type?:
            | Database["public"]["Enums"]["match_type_enum"]
            | null
          preferred_play_attributes?:
            | Database["public"]["Enums"]["play_attribute_enum"][]
            | null
          preferred_play_style?:
            | Database["public"]["Enums"]["play_style_enum"]
            | null
          sport_id?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "player_sport_active_rating_score_id_fkey"
            columns: ["active_rating_score_id"]
            isOneToOne: false
            referencedRelation: "player_rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_sport_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_sport_preferred_facility_id_fkey"
            columns: ["preferred_facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_sport_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      player_sport_play_attribute: {
        Row: {
          created_at: string
          id: string
          play_attribute_id: string
          player_sport_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          id?: string
          play_attribute_id: string
          player_sport_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          play_attribute_id?: string
          player_sport_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_sport_play_attribute_play_attribute_id_fkey"
            columns: ["play_attribute_id"]
            isOneToOne: false
            referencedRelation: "play_attribute"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_sport_play_attribute_player_sport_id_fkey"
            columns: ["player_sport_id"]
            isOneToOne: false
            referencedRelation: "player_sport"
            referencedColumns: ["id"]
          },
        ]
      }
      player_sport_play_style: {
        Row: {
          created_at: string
          id: string
          play_style_id: string
          player_sport_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          id?: string
          play_style_id: string
          player_sport_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          play_style_id?: string
          player_sport_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_sport_play_style_play_style_id_fkey"
            columns: ["play_style_id"]
            isOneToOne: false
            referencedRelation: "play_style"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_sport_play_style_player_sport_id_fkey"
            columns: ["player_sport_id"]
            isOneToOne: true
            referencedRelation: "player_sport"
            referencedColumns: ["id"]
          },
        ]
      }
      player_streak: {
        Row: {
          created_at: string
          current_streak: number
          freeze_cap: number
          freeze_inventory: number
          last_checkin_week_start: string | null
          last_evaluated_week_start: string | null
          longest_streak: number
          player_id: string
          sport_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          current_streak?: number
          freeze_cap?: number
          freeze_inventory?: number
          last_checkin_week_start?: string | null
          last_evaluated_week_start?: string | null
          longest_streak?: number
          player_id: string
          sport_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          current_streak?: number
          freeze_cap?: number
          freeze_inventory?: number
          last_checkin_week_start?: string | null
          last_evaluated_week_start?: string | null
          longest_streak?: number
          player_id?: string
          sport_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_streak_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_streak_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      player_stripe_account: {
        Row: {
          charges_enabled: boolean
          created_at: string
          details_submitted: boolean
          id: string
          onboarding_completed: boolean
          payouts_enabled: boolean
          player_id: string
          stripe_account_id: string
          updated_at: string
        }
        Insert: {
          charges_enabled?: boolean
          created_at?: string
          details_submitted?: boolean
          id?: string
          onboarding_completed?: boolean
          payouts_enabled?: boolean
          player_id: string
          stripe_account_id: string
          updated_at?: string
        }
        Update: {
          charges_enabled?: boolean
          created_at?: string
          details_submitted?: boolean
          id?: string
          onboarding_completed?: boolean
          payouts_enabled?: boolean
          player_id?: string
          stripe_account_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_stripe_account_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: true
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_subscription: {
        Row: {
          cancellation_date: string | null
          created_at: string | null
          current_period_end: string | null
          current_period_start: string | null
          entitlements: Json | null
          grace_period_expires_at: string | null
          id: string
          in_grace_period: boolean | null
          last_revenuecat_event: string | null
          original_transaction_id: string | null
          player_id: string
          product_identifier: string | null
          revenuecat_customer_id: string | null
          status: string
          store: string | null
          updated_at: string | null
        }
        Insert: {
          cancellation_date?: string | null
          created_at?: string | null
          current_period_end?: string | null
          current_period_start?: string | null
          entitlements?: Json | null
          grace_period_expires_at?: string | null
          id?: string
          in_grace_period?: boolean | null
          last_revenuecat_event?: string | null
          original_transaction_id?: string | null
          player_id: string
          product_identifier?: string | null
          revenuecat_customer_id?: string | null
          status?: string
          store?: string | null
          updated_at?: string | null
        }
        Update: {
          cancellation_date?: string | null
          created_at?: string | null
          current_period_end?: string | null
          current_period_start?: string | null
          entitlements?: Json | null
          grace_period_expires_at?: string | null
          id?: string
          in_grace_period?: boolean | null
          last_revenuecat_event?: string | null
          original_transaction_id?: string | null
          player_id?: string
          product_identifier?: string | null
          revenuecat_customer_id?: string | null
          status?: string
          store?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "player_subscription_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: true
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      player_weekly_checkin: {
        Row: {
          completed_at: string
          freeze_consumed: boolean
          freeze_used: boolean
          frequency_goal: number | null
          goal_is_explicit: boolean
          player_id: string
          sessions_played: number | null
          sport_id: string
          week_start_date: string
        }
        Insert: {
          completed_at?: string
          freeze_consumed?: boolean
          freeze_used?: boolean
          frequency_goal?: number | null
          goal_is_explicit?: boolean
          player_id: string
          sessions_played?: number | null
          sport_id: string
          week_start_date: string
        }
        Update: {
          completed_at?: string
          freeze_consumed?: boolean
          freeze_used?: boolean
          frequency_goal?: number | null
          goal_is_explicit?: boolean
          player_id?: string
          sessions_played?: number | null
          sport_id?: string
          week_start_date?: string
        }
        Relationships: [
          {
            foreignKeyName: "player_weekly_checkin_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "player_weekly_checkin_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      policy_versions: {
        Row: {
          current_version: number
          policy_type: string
          updated_at: string
        }
        Insert: {
          current_version?: number
          policy_type: string
          updated_at?: string
        }
        Update: {
          current_version?: number
          policy_type?: string
          updated_at?: string
        }
        Relationships: []
      }
      pricing_rule: {
        Row: {
          court_id: string | null
          created_at: string | null
          currency: string | null
          days_of_week: number[]
          end_time: string
          facility_id: string | null
          id: string
          is_active: boolean | null
          name: string
          organization_id: string
          price_cents: number
          priority: number | null
          start_time: string
          updated_at: string | null
          valid_from: string | null
          valid_until: string | null
        }
        Insert: {
          court_id?: string | null
          created_at?: string | null
          currency?: string | null
          days_of_week: number[]
          end_time: string
          facility_id?: string | null
          id?: string
          is_active?: boolean | null
          name: string
          organization_id: string
          price_cents: number
          priority?: number | null
          start_time: string
          updated_at?: string | null
          valid_from?: string | null
          valid_until?: string | null
        }
        Update: {
          court_id?: string | null
          created_at?: string | null
          currency?: string | null
          days_of_week?: number[]
          end_time?: string
          facility_id?: string | null
          id?: string
          is_active?: boolean | null
          name?: string
          organization_id?: string
          price_cents?: number
          priority?: number | null
          start_time?: string
          updated_at?: string | null
          valid_from?: string | null
          valid_until?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "pricing_rule_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "pricing_rule_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "pricing_rule_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
        ]
      }
      profile: {
        Row: {
          account_status: Database["public"]["Enums"]["account_status"] | null
          acquisition_channel: string | null
          bio: string | null
          birth_date: string | null
          created_at: string | null
          display_name: string | null
          email: string
          email_status: string
          email_verified: boolean | null
          first_name: string | null
          id: string
          is_active: boolean | null
          is_demo: boolean
          is_house_organizer: boolean
          last_active_at: string | null
          last_availability_refresh_sent_at: string | null
          last_morning_digest_sent_at: string | null
          last_name: string | null
          onboarding_completed: boolean | null
          phone: string | null
          phone_verified: boolean | null
          preferred_locale: Database["public"]["Enums"]["locale_enum"] | null
          profile_picture_url: string | null
          referral_code: string | null
          referral_invitation_type: string | null
          referral_target_id: string | null
          referred_by: string | null
          updated_at: string | null
          utm_campaign: string | null
          utm_content: string | null
          utm_medium: string | null
          utm_source: string | null
          utm_term: string | null
        }
        Insert: {
          account_status?: Database["public"]["Enums"]["account_status"] | null
          acquisition_channel?: string | null
          bio?: string | null
          birth_date?: string | null
          created_at?: string | null
          display_name?: string | null
          email: string
          email_status?: string
          email_verified?: boolean | null
          first_name?: string | null
          id: string
          is_active?: boolean | null
          is_demo?: boolean
          is_house_organizer?: boolean
          last_active_at?: string | null
          last_availability_refresh_sent_at?: string | null
          last_morning_digest_sent_at?: string | null
          last_name?: string | null
          onboarding_completed?: boolean | null
          phone?: string | null
          phone_verified?: boolean | null
          preferred_locale?: Database["public"]["Enums"]["locale_enum"] | null
          profile_picture_url?: string | null
          referral_code?: string | null
          referral_invitation_type?: string | null
          referral_target_id?: string | null
          referred_by?: string | null
          updated_at?: string | null
          utm_campaign?: string | null
          utm_content?: string | null
          utm_medium?: string | null
          utm_source?: string | null
          utm_term?: string | null
        }
        Update: {
          account_status?: Database["public"]["Enums"]["account_status"] | null
          acquisition_channel?: string | null
          bio?: string | null
          birth_date?: string | null
          created_at?: string | null
          display_name?: string | null
          email?: string
          email_status?: string
          email_verified?: boolean | null
          first_name?: string | null
          id?: string
          is_active?: boolean | null
          is_demo?: boolean
          is_house_organizer?: boolean
          last_active_at?: string | null
          last_availability_refresh_sent_at?: string | null
          last_morning_digest_sent_at?: string | null
          last_name?: string | null
          onboarding_completed?: boolean | null
          phone?: string | null
          phone_verified?: boolean | null
          preferred_locale?: Database["public"]["Enums"]["locale_enum"] | null
          profile_picture_url?: string | null
          referral_code?: string | null
          referral_invitation_type?: string | null
          referral_target_id?: string | null
          referred_by?: string | null
          updated_at?: string | null
          utm_campaign?: string | null
          utm_content?: string | null
          utm_medium?: string | null
          utm_source?: string | null
          utm_term?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "profile_referred_by_fkey"
            columns: ["referred_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      program: {
        Row: {
          age_max: number | null
          age_min: number | null
          allow_installments: boolean
          auto_block_courts: boolean
          cancellation_policy: Json | null
          cancelled_at: string | null
          cover_image_url: string | null
          created_at: string
          currency: string
          current_participants: number
          deposit_cents: number | null
          description: string | null
          end_date: string | null
          facility_id: string | null
          id: string
          installment_count: number | null
          max_participants: number | null
          metadata: Json | null
          min_participants: number | null
          name: string
          organization_id: string
          price_cents: number
          published_at: string | null
          registration_deadline: string | null
          registration_opens_at: string | null
          skill_level_max: string | null
          skill_level_min: string | null
          sport_id: string | null
          start_date: string
          status: Database["public"]["Enums"]["program_status_enum"]
          type: Database["public"]["Enums"]["program_type_enum"]
          updated_at: string
          waitlist_enabled: boolean
          waitlist_limit: number | null
        }
        Insert: {
          age_max?: number | null
          age_min?: number | null
          allow_installments?: boolean
          auto_block_courts?: boolean
          cancellation_policy?: Json | null
          cancelled_at?: string | null
          cover_image_url?: string | null
          created_at?: string
          currency?: string
          current_participants?: number
          deposit_cents?: number | null
          description?: string | null
          end_date?: string | null
          facility_id?: string | null
          id?: string
          installment_count?: number | null
          max_participants?: number | null
          metadata?: Json | null
          min_participants?: number | null
          name: string
          organization_id: string
          price_cents: number
          published_at?: string | null
          registration_deadline?: string | null
          registration_opens_at?: string | null
          skill_level_max?: string | null
          skill_level_min?: string | null
          sport_id?: string | null
          start_date: string
          status?: Database["public"]["Enums"]["program_status_enum"]
          type?: Database["public"]["Enums"]["program_type_enum"]
          updated_at?: string
          waitlist_enabled?: boolean
          waitlist_limit?: number | null
        }
        Update: {
          age_max?: number | null
          age_min?: number | null
          allow_installments?: boolean
          auto_block_courts?: boolean
          cancellation_policy?: Json | null
          cancelled_at?: string | null
          cover_image_url?: string | null
          created_at?: string
          currency?: string
          current_participants?: number
          deposit_cents?: number | null
          description?: string | null
          end_date?: string | null
          facility_id?: string | null
          id?: string
          installment_count?: number | null
          max_participants?: number | null
          metadata?: Json | null
          min_participants?: number | null
          name?: string
          organization_id?: string
          price_cents?: number
          published_at?: string | null
          registration_deadline?: string | null
          registration_opens_at?: string | null
          skill_level_max?: string | null
          skill_level_min?: string | null
          sport_id?: string | null
          start_date?: string
          status?: Database["public"]["Enums"]["program_status_enum"]
          type?: Database["public"]["Enums"]["program_type_enum"]
          updated_at?: string
          waitlist_enabled?: boolean
          waitlist_limit?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "program_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organization"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      program_instructor: {
        Row: {
          created_at: string
          id: string
          instructor_id: string
          is_primary: boolean
          program_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          instructor_id: string
          is_primary?: boolean
          program_id: string
        }
        Update: {
          created_at?: string
          id?: string
          instructor_id?: string
          is_primary?: boolean
          program_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "program_instructor_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructor_profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_instructor_program_id_fkey"
            columns: ["program_id"]
            isOneToOne: false
            referencedRelation: "program"
            referencedColumns: ["id"]
          },
        ]
      }
      program_registration: {
        Row: {
          cancelled_at: string | null
          confirmed_at: string | null
          created_at: string
          currency: string
          emergency_contact_name: string | null
          emergency_contact_phone: string | null
          id: string
          notes: string | null
          paid_amount_cents: number
          payment_plan: Database["public"]["Enums"]["payment_plan_enum"]
          player_id: string
          program_id: string
          refund_amount_cents: number
          refunded_at: string | null
          registered_at: string
          registered_by: string
          status: Database["public"]["Enums"]["registration_status_enum"]
          stripe_customer_id: string | null
          total_amount_cents: number
          updated_at: string
        }
        Insert: {
          cancelled_at?: string | null
          confirmed_at?: string | null
          created_at?: string
          currency?: string
          emergency_contact_name?: string | null
          emergency_contact_phone?: string | null
          id?: string
          notes?: string | null
          paid_amount_cents?: number
          payment_plan?: Database["public"]["Enums"]["payment_plan_enum"]
          player_id: string
          program_id: string
          refund_amount_cents?: number
          refunded_at?: string | null
          registered_at?: string
          registered_by: string
          status?: Database["public"]["Enums"]["registration_status_enum"]
          stripe_customer_id?: string | null
          total_amount_cents: number
          updated_at?: string
        }
        Update: {
          cancelled_at?: string | null
          confirmed_at?: string | null
          created_at?: string
          currency?: string
          emergency_contact_name?: string | null
          emergency_contact_phone?: string | null
          id?: string
          notes?: string | null
          paid_amount_cents?: number
          payment_plan?: Database["public"]["Enums"]["payment_plan_enum"]
          player_id?: string
          program_id?: string
          refund_amount_cents?: number
          refunded_at?: string | null
          registered_at?: string
          registered_by?: string
          status?: Database["public"]["Enums"]["registration_status_enum"]
          stripe_customer_id?: string | null
          total_amount_cents?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "program_registration_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_registration_program_id_fkey"
            columns: ["program_id"]
            isOneToOne: false
            referencedRelation: "program"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_registration_registered_by_fkey"
            columns: ["registered_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      program_session: {
        Row: {
          cancelled_at: string | null
          created_at: string
          date: string
          end_time: string
          id: string
          is_cancelled: boolean
          location_override: string | null
          notes: string | null
          program_id: string
          start_time: string
          updated_at: string
        }
        Insert: {
          cancelled_at?: string | null
          created_at?: string
          date: string
          end_time: string
          id?: string
          is_cancelled?: boolean
          location_override?: string | null
          notes?: string | null
          program_id: string
          start_time: string
          updated_at?: string
        }
        Update: {
          cancelled_at?: string | null
          created_at?: string
          date?: string
          end_time?: string
          id?: string
          is_cancelled?: boolean
          location_override?: string | null
          notes?: string | null
          program_id?: string
          start_time?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "program_session_program_id_fkey"
            columns: ["program_id"]
            isOneToOne: false
            referencedRelation: "program"
            referencedColumns: ["id"]
          },
        ]
      }
      program_session_court: {
        Row: {
          booking_id: string | null
          court_id: string
          created_at: string
          id: string
          session_id: string
        }
        Insert: {
          booking_id?: string | null
          court_id: string
          created_at?: string
          id?: string
          session_id: string
        }
        Update: {
          booking_id?: string | null
          court_id?: string
          created_at?: string
          id?: string
          session_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "program_session_court_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "booking"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_session_court_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_session_court_session_id_fkey"
            columns: ["session_id"]
            isOneToOne: false
            referencedRelation: "program_session"
            referencedColumns: ["id"]
          },
        ]
      }
      program_waitlist: {
        Row: {
          added_by: string
          created_at: string
          id: string
          notes: string | null
          notification_sent_at: string | null
          player_id: string
          position: number
          program_id: string
          promoted_at: string | null
          promotion_expires_at: string | null
          registration_id: string | null
          updated_at: string
        }
        Insert: {
          added_by: string
          created_at?: string
          id?: string
          notes?: string | null
          notification_sent_at?: string | null
          player_id: string
          position: number
          program_id: string
          promoted_at?: string | null
          promotion_expires_at?: string | null
          registration_id?: string | null
          updated_at?: string
        }
        Update: {
          added_by?: string
          created_at?: string
          id?: string
          notes?: string | null
          notification_sent_at?: string | null
          player_id?: string
          position?: number
          program_id?: string
          promoted_at?: string | null
          promotion_expires_at?: string | null
          registration_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "program_waitlist_added_by_fkey"
            columns: ["added_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_waitlist_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_waitlist_program_id_fkey"
            columns: ["program_id"]
            isOneToOne: false
            referencedRelation: "program"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "program_waitlist_registration_id_fkey"
            columns: ["registration_id"]
            isOneToOne: false
            referencedRelation: "program_registration"
            referencedColumns: ["id"]
          },
        ]
      }
      proof_endorsement: {
        Row: {
          created_at: string
          id: string
          is_approved: boolean
          proof_id: string
          reviewer_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          id?: string
          is_approved: boolean
          proof_id: string
          reviewer_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          is_approved?: boolean
          proof_id?: string
          reviewer_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "proof_endorsement_proof_id_fkey"
            columns: ["proof_id"]
            isOneToOne: false
            referencedRelation: "rating_proof"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "proof_endorsement_reviewer_id_fkey"
            columns: ["reviewer_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      proof_reaction: {
        Row: {
          created_at: string
          id: string
          proof_id: string
          reaction: string
          reactor_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          id?: string
          proof_id: string
          reaction: string
          reactor_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          proof_id?: string
          reaction?: string
          reactor_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "proof_reaction_proof_id_fkey"
            columns: ["proof_id"]
            isOneToOne: false
            referencedRelation: "rating_proof"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "proof_reaction_reactor_id_fkey"
            columns: ["reactor_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      proof_report: {
        Row: {
          admin_notes: string | null
          created_at: string
          description: string | null
          id: string
          priority: string | null
          proof_id: string
          reason: Database["public"]["Enums"]["proof_report_reason_enum"]
          reporter_id: string
          reviewed_at: string | null
          reviewed_by: string | null
          status: Database["public"]["Enums"]["report_status_enum"]
          updated_at: string
        }
        Insert: {
          admin_notes?: string | null
          created_at?: string
          description?: string | null
          id?: string
          priority?: string | null
          proof_id: string
          reason: Database["public"]["Enums"]["proof_report_reason_enum"]
          reporter_id: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["report_status_enum"]
          updated_at?: string
        }
        Update: {
          admin_notes?: string | null
          created_at?: string
          description?: string | null
          id?: string
          priority?: string | null
          proof_id?: string
          reason?: Database["public"]["Enums"]["proof_report_reason_enum"]
          reporter_id?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["report_status_enum"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "proof_report_proof_id_fkey"
            columns: ["proof_id"]
            isOneToOne: false
            referencedRelation: "rating_proof"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "proof_report_reporter_id_fkey"
            columns: ["reporter_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "proof_report_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "admin"
            referencedColumns: ["id"]
          },
        ]
      }
      raffle_entry: {
        Row: {
          created_at: string
          email: string
          id: string
        }
        Insert: {
          created_at?: string
          email: string
          id?: string
        }
        Update: {
          created_at?: string
          email?: string
          id?: string
        }
        Relationships: []
      }
      ranking_season: {
        Row: {
          code: string
          created_at: string
          ends_at: string
          id: string
          label: string
          starts_at: string
        }
        Insert: {
          code: string
          created_at?: string
          ends_at: string
          id?: string
          label: string
          starts_at: string
        }
        Update: {
          code?: string
          created_at?: string
          ends_at?: string
          id?: string
          label?: string
          starts_at?: string
        }
        Relationships: []
      }
      rating_proof: {
        Row: {
          auto_flag_confidence: number | null
          auto_flag_media_kind: string | null
          auto_flag_model: string | null
          auto_flag_reason: string | null
          auto_flag_status: Database["public"]["Enums"]["proof_auto_flag_status_enum"]
          auto_flagged_at: string | null
          created_at: string
          description: string | null
          external_url: string | null
          file_id: string | null
          id: string
          is_active: boolean
          player_rating_score_id: string
          proof_type: Database["public"]["Enums"]["proof_type_enum"]
          rating_score_id: string | null
          review_notes: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          status: Database["public"]["Enums"]["proof_status_enum"]
          title: string
          updated_at: string
        }
        Insert: {
          auto_flag_confidence?: number | null
          auto_flag_media_kind?: string | null
          auto_flag_model?: string | null
          auto_flag_reason?: string | null
          auto_flag_status?: Database["public"]["Enums"]["proof_auto_flag_status_enum"]
          auto_flagged_at?: string | null
          created_at?: string
          description?: string | null
          external_url?: string | null
          file_id?: string | null
          id?: string
          is_active?: boolean
          player_rating_score_id: string
          proof_type: Database["public"]["Enums"]["proof_type_enum"]
          rating_score_id?: string | null
          review_notes?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["proof_status_enum"]
          title: string
          updated_at?: string
        }
        Update: {
          auto_flag_confidence?: number | null
          auto_flag_media_kind?: string | null
          auto_flag_model?: string | null
          auto_flag_reason?: string | null
          auto_flag_status?: Database["public"]["Enums"]["proof_auto_flag_status_enum"]
          auto_flagged_at?: string | null
          created_at?: string
          description?: string | null
          external_url?: string | null
          file_id?: string | null
          id?: string
          is_active?: boolean
          player_rating_score_id?: string
          proof_type?: Database["public"]["Enums"]["proof_type_enum"]
          rating_score_id?: string | null
          review_notes?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["proof_status_enum"]
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "rating_proof_file_id_fkey"
            columns: ["file_id"]
            isOneToOne: false
            referencedRelation: "file"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "rating_proof_player_rating_score_id_fkey"
            columns: ["player_rating_score_id"]
            isOneToOne: false
            referencedRelation: "player_rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "rating_proof_rating_score_id_fkey"
            columns: ["rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "rating_proof_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      rating_proof_review: {
        Row: {
          auto_flag_confidence: number | null
          auto_flag_media_kind: string | null
          auto_flag_model: string | null
          auto_flag_reason: string | null
          auto_flag_status: Database["public"]["Enums"]["proof_auto_flag_status_enum"]
          auto_flagged_at: string | null
          proof_id: string
          review_notes: string | null
        }
        Insert: {
          auto_flag_confidence?: number | null
          auto_flag_media_kind?: string | null
          auto_flag_model?: string | null
          auto_flag_reason?: string | null
          auto_flag_status?: Database["public"]["Enums"]["proof_auto_flag_status_enum"]
          auto_flagged_at?: string | null
          proof_id: string
          review_notes?: string | null
        }
        Update: {
          auto_flag_confidence?: number | null
          auto_flag_media_kind?: string | null
          auto_flag_model?: string | null
          auto_flag_reason?: string | null
          auto_flag_status?: Database["public"]["Enums"]["proof_auto_flag_status_enum"]
          auto_flagged_at?: string | null
          proof_id?: string
          review_notes?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "rating_proof_review_proof_id_fkey"
            columns: ["proof_id"]
            isOneToOne: true
            referencedRelation: "rating_proof"
            referencedColumns: ["id"]
          },
        ]
      }
      rating_reference_request: {
        Row: {
          created_at: string
          expires_at: string
          id: string
          message: string | null
          player_rating_score_id: string
          rating_score_id: string | null
          rating_supported: boolean
          referee_id: string
          requester_id: string
          responded_at: string | null
          response_message: string | null
          status: Database["public"]["Enums"]["rating_request_status_enum"]
          updated_at: string
        }
        Insert: {
          created_at?: string
          expires_at: string
          id?: string
          message?: string | null
          player_rating_score_id: string
          rating_score_id?: string | null
          rating_supported?: boolean
          referee_id: string
          requester_id: string
          responded_at?: string | null
          response_message?: string | null
          status?: Database["public"]["Enums"]["rating_request_status_enum"]
          updated_at?: string
        }
        Update: {
          created_at?: string
          expires_at?: string
          id?: string
          message?: string | null
          player_rating_score_id?: string
          rating_score_id?: string | null
          rating_supported?: boolean
          referee_id?: string
          requester_id?: string
          responded_at?: string | null
          response_message?: string | null
          status?: Database["public"]["Enums"]["rating_request_status_enum"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "rating_reference_request_rating_score_id_fkey"
            columns: ["rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "rating_reference_request_referee_id_fkey"
            columns: ["referee_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "rating_reference_request_requester_id_fkey"
            columns: ["requester_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "rating_reference_requests_player_rating_score_id_fkey"
            columns: ["player_rating_score_id"]
            isOneToOne: false
            referencedRelation: "player_rating_score"
            referencedColumns: ["id"]
          },
        ]
      }
      rating_score: {
        Row: {
          created_at: string
          description: string | null
          id: string
          label: string
          max_value: number | null
          min_value: number | null
          rating_system_id: string
          skill_level: Database["public"]["Enums"]["skill_level"] | null
          updated_at: string
          value: number | null
        }
        Insert: {
          created_at?: string
          description?: string | null
          id?: string
          label: string
          max_value?: number | null
          min_value?: number | null
          rating_system_id: string
          skill_level?: Database["public"]["Enums"]["skill_level"] | null
          updated_at?: string
          value?: number | null
        }
        Update: {
          created_at?: string
          description?: string | null
          id?: string
          label?: string
          max_value?: number | null
          min_value?: number | null
          rating_system_id?: string
          skill_level?: Database["public"]["Enums"]["skill_level"] | null
          updated_at?: string
          value?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "rating_scores_rating_system_id_fkey"
            columns: ["rating_system_id"]
            isOneToOne: false
            referencedRelation: "rating_system"
            referencedColumns: ["id"]
          },
        ]
      }
      rating_system: {
        Row: {
          code: Database["public"]["Enums"]["rating_system_code_enum"]
          created_at: string
          default_initial_value: number | null
          description: string | null
          id: string
          is_active: boolean
          max_value: number
          min_for_referral: number | null
          min_value: number
          name: string
          sport_id: string
          step: number
          updated_at: string
        }
        Insert: {
          code: Database["public"]["Enums"]["rating_system_code_enum"]
          created_at?: string
          default_initial_value?: number | null
          description?: string | null
          id?: string
          is_active?: boolean
          max_value: number
          min_for_referral?: number | null
          min_value: number
          name: string
          sport_id: string
          step?: number
          updated_at?: string
        }
        Update: {
          code?: Database["public"]["Enums"]["rating_system_code_enum"]
          created_at?: string
          default_initial_value?: number | null
          description?: string | null
          id?: string
          is_active?: boolean
          max_value?: number
          min_for_referral?: number | null
          min_value?: number
          name?: string
          sport_id?: string
          step?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "rating_systems_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      reference_request: {
        Row: {
          claimed_rating_score_id: string
          completed_at: string | null
          created_at: string
          expires_at: string | null
          id: string
          referee_comment: string | null
          referee_id: string
          reference_rating_score_id: string | null
          reference_rating_value: number | null
          requester_id: string
          responded_at: string | null
          sport_id: string
          status: string
        }
        Insert: {
          claimed_rating_score_id: string
          completed_at?: string | null
          created_at?: string
          expires_at?: string | null
          id?: string
          referee_comment?: string | null
          referee_id: string
          reference_rating_score_id?: string | null
          reference_rating_value?: number | null
          requester_id: string
          responded_at?: string | null
          sport_id: string
          status?: string
        }
        Update: {
          claimed_rating_score_id?: string
          completed_at?: string | null
          created_at?: string
          expires_at?: string | null
          id?: string
          referee_comment?: string | null
          referee_id?: string
          reference_rating_score_id?: string | null
          reference_rating_value?: number | null
          requester_id?: string
          responded_at?: string | null
          sport_id?: string
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "reference_request_claimed_rating_score_id_fkey"
            columns: ["claimed_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reference_request_referee_id_fkey"
            columns: ["referee_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reference_request_reference_rating_score_id_fkey"
            columns: ["reference_rating_score_id"]
            isOneToOne: false
            referencedRelation: "rating_score"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reference_request_requester_id_fkey"
            columns: ["requester_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reference_request_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      referral_contest: {
        Row: {
          created_at: string
          end_at: string
          id: string
          is_active: boolean
          max_winners: number
          prize_description: string
          prize_description_en: string | null
          prize_description_fr: string | null
          start_at: string
          title: string
          title_en: string | null
          title_fr: string | null
        }
        Insert: {
          created_at?: string
          end_at: string
          id?: string
          is_active?: boolean
          max_winners?: number
          prize_description: string
          prize_description_en?: string | null
          prize_description_fr?: string | null
          start_at: string
          title: string
          title_en?: string | null
          title_fr?: string | null
        }
        Update: {
          created_at?: string
          end_at?: string
          id?: string
          is_active?: boolean
          max_winners?: number
          prize_description?: string
          prize_description_en?: string | null
          prize_description_fr?: string | null
          start_at?: string
          title?: string
          title_en?: string | null
          title_fr?: string | null
        }
        Relationships: []
      }
      referral_invite: {
        Row: {
          created_at: string | null
          email: string
          id: string
          referrer_id: string
        }
        Insert: {
          created_at?: string | null
          email: string
          id?: string
          referrer_id: string
        }
        Update: {
          created_at?: string | null
          email?: string
          id?: string
          referrer_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "referral_invite_referrer_id_fkey"
            columns: ["referrer_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      referral_link_click: {
        Row: {
          created_at: string
          device_fingerprint: string
          id: string
          invitation_type: string | null
          ip_address: string | null
          referral_code: string
          referrer_host: string | null
          target_id: string | null
          user_agent: string | null
          utm_campaign: string | null
          utm_content: string | null
          utm_medium: string | null
          utm_source: string | null
          utm_term: string | null
          web_distinct_id: string | null
        }
        Insert: {
          created_at?: string
          device_fingerprint: string
          id?: string
          invitation_type?: string | null
          ip_address?: string | null
          referral_code: string
          referrer_host?: string | null
          target_id?: string | null
          user_agent?: string | null
          utm_campaign?: string | null
          utm_content?: string | null
          utm_medium?: string | null
          utm_source?: string | null
          utm_term?: string | null
          web_distinct_id?: string | null
        }
        Update: {
          created_at?: string
          device_fingerprint?: string
          id?: string
          invitation_type?: string | null
          ip_address?: string | null
          referral_code?: string
          referrer_host?: string | null
          target_id?: string | null
          user_agent?: string | null
          utm_campaign?: string | null
          utm_content?: string | null
          utm_medium?: string | null
          utm_source?: string | null
          utm_term?: string | null
          web_distinct_id?: string | null
        }
        Relationships: []
      }
      registration_payment: {
        Row: {
          amount_cents: number
          created_at: string
          currency: string
          due_date: string
          failed_at: string | null
          failure_reason: string | null
          id: string
          installment_number: number
          next_retry_at: string | null
          paid_at: string | null
          refund_amount_cents: number | null
          refunded_at: string | null
          registration_id: string
          retry_count: number
          status: Database["public"]["Enums"]["registration_payment_status_enum"]
          stripe_charge_id: string | null
          stripe_customer_id: string | null
          stripe_payment_intent_id: string | null
          total_installments: number
          updated_at: string
        }
        Insert: {
          amount_cents: number
          created_at?: string
          currency?: string
          due_date: string
          failed_at?: string | null
          failure_reason?: string | null
          id?: string
          installment_number?: number
          next_retry_at?: string | null
          paid_at?: string | null
          refund_amount_cents?: number | null
          refunded_at?: string | null
          registration_id: string
          retry_count?: number
          status?: Database["public"]["Enums"]["registration_payment_status_enum"]
          stripe_charge_id?: string | null
          stripe_customer_id?: string | null
          stripe_payment_intent_id?: string | null
          total_installments?: number
          updated_at?: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          currency?: string
          due_date?: string
          failed_at?: string | null
          failure_reason?: string | null
          id?: string
          installment_number?: number
          next_retry_at?: string | null
          paid_at?: string | null
          refund_amount_cents?: number | null
          refunded_at?: string | null
          registration_id?: string
          retry_count?: number
          status?: Database["public"]["Enums"]["registration_payment_status_enum"]
          stripe_charge_id?: string | null
          stripe_customer_id?: string | null
          stripe_payment_intent_id?: string | null
          total_installments?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "registration_payment_registration_id_fkey"
            columns: ["registration_id"]
            isOneToOne: false
            referencedRelation: "program_registration"
            referencedColumns: ["id"]
          },
        ]
      }
      report: {
        Row: {
          created_at: string | null
          description: string | null
          id: string
          match_id: string | null
          reason: Database["public"]["Enums"]["report_reason"]
          reported_id: string
          reporter_id: string
          resolution_notes: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          status: Database["public"]["Enums"]["report_status"] | null
          updated_at: string | null
        }
        Insert: {
          created_at?: string | null
          description?: string | null
          id?: string
          match_id?: string | null
          reason: Database["public"]["Enums"]["report_reason"]
          reported_id: string
          reporter_id: string
          resolution_notes?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["report_status"] | null
          updated_at?: string | null
        }
        Update: {
          created_at?: string | null
          description?: string | null
          id?: string
          match_id?: string | null
          reason?: Database["public"]["Enums"]["report_reason"]
          reported_id?: string
          reporter_id?: string
          resolution_notes?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["report_status"] | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "report_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "report_reported_id_fkey"
            columns: ["reported_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_reporter_id_fkey"
            columns: ["reporter_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      reputation_config: {
        Row: {
          created_at: string
          decay_enabled: boolean
          decay_half_life_days: number | null
          default_impact: number
          event_type: Database["public"]["Enums"]["reputation_event_type"]
          id: string
          is_active: boolean
          max_impact: number | null
          min_impact: number | null
          updated_at: string
        }
        Insert: {
          created_at?: string
          decay_enabled?: boolean
          decay_half_life_days?: number | null
          default_impact: number
          event_type: Database["public"]["Enums"]["reputation_event_type"]
          id?: string
          is_active?: boolean
          max_impact?: number | null
          min_impact?: number | null
          updated_at?: string
        }
        Update: {
          created_at?: string
          decay_enabled?: boolean
          decay_half_life_days?: number | null
          default_impact?: number
          event_type?: Database["public"]["Enums"]["reputation_event_type"]
          id?: string
          is_active?: boolean
          max_impact?: number | null
          min_impact?: number | null
          updated_at?: string
        }
        Relationships: []
      }
      reputation_event: {
        Row: {
          base_impact: number
          caused_by_player_id: string | null
          created_at: string
          event_occurred_at: string
          event_type: Database["public"]["Enums"]["reputation_event_type"]
          id: string
          match_id: string | null
          metadata: Json | null
          player_id: string
        }
        Insert: {
          base_impact: number
          caused_by_player_id?: string | null
          created_at?: string
          event_occurred_at?: string
          event_type: Database["public"]["Enums"]["reputation_event_type"]
          id?: string
          match_id?: string | null
          metadata?: Json | null
          player_id: string
        }
        Update: {
          base_impact?: number
          caused_by_player_id?: string | null
          created_at?: string
          event_occurred_at?: string
          event_type?: Database["public"]["Enums"]["reputation_event_type"]
          id?: string
          match_id?: string | null
          metadata?: Json | null
          player_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "reputation_event_caused_by_player_id_fkey"
            columns: ["caused_by_player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reputation_event_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reputation_event_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "reputation_event_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      revenuecat_event_log: {
        Row: {
          app_user_id: string | null
          event_id: string
          event_type: string
          payload: Json
          received_at: string
        }
        Insert: {
          app_user_id?: string | null
          event_id: string
          event_type: string
          payload: Json
          received_at?: string
        }
        Update: {
          app_user_id?: string | null
          event_id?: string
          event_type?: string
          payload?: Json
          received_at?: string
        }
        Relationships: []
      }
      score_confirmation: {
        Row: {
          action: string
          confirmed_at: string
          id: string
          match_result_id: string
          player_id: string
          reason: string | null
        }
        Insert: {
          action?: string
          confirmed_at?: string
          id?: string
          match_result_id: string
          player_id: string
          reason?: string | null
        }
        Update: {
          action?: string
          confirmed_at?: string
          id?: string
          match_result_id?: string
          player_id?: string
          reason?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "score_confirmation_match_result_id_fkey"
            columns: ["match_result_id"]
            isOneToOne: false
            referencedRelation: "match_result"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "score_confirmation_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      screen_analytics: {
        Row: {
          created_at: string
          duration_seconds: number | null
          id: string
          metadata: Json | null
          player_id: string | null
          screen_name: string
          sport_id: string | null
          view_ended_at: string | null
          view_started_at: string
        }
        Insert: {
          created_at?: string
          duration_seconds?: number | null
          id?: string
          metadata?: Json | null
          player_id?: string | null
          screen_name: string
          sport_id?: string | null
          view_ended_at?: string | null
          view_started_at?: string
        }
        Update: {
          created_at?: string
          duration_seconds?: number | null
          id?: string
          metadata?: Json | null
          player_id?: string | null
          screen_name?: string
          sport_id?: string | null
          view_ended_at?: string | null
          view_started_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "screen_analytics_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "screen_analytics_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      season_members: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          enrolled_at: string
          id: string
          invited_by: string | null
          season_id: string
          status: Database["public"]["Enums"]["season_member_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          created_at?: string
          enrolled_at?: string
          id?: string
          invited_by?: string | null
          season_id: string
          status?: Database["public"]["Enums"]["season_member_status"]
          terms_accepted_at?: string | null
          terms_version?: number | null
          updated_at?: string
          user_id: string
          version?: number
          withdrawn_at?: string | null
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          created_at?: string
          enrolled_at?: string
          id?: string
          invited_by?: string | null
          season_id?: string
          status?: Database["public"]["Enums"]["season_member_status"]
          terms_accepted_at?: string | null
          terms_version?: number | null
          updated_at?: string
          user_id?: string
          version?: number
          withdrawn_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "season_members_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "season_members_invited_by_fkey"
            columns: ["invited_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "season_members_season_id_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "seasons"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "season_members_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      season_rankings: {
        Row: {
          created_at: string
          draws: number
          games_lost: number
          games_won: number
          id: string
          last_recalculated_at: string
          losses: number
          matches_played: number
          no_shows: number
          points: number
          rank: number | null
          season_id: string
          sessions_attended: number
          sessions_eligible: number
          sets_lost: number
          sets_won: number
          tiebreak_seed: number | null
          updated_at: string
          user_id: string
          wins: number
        }
        Insert: {
          created_at?: string
          draws?: number
          games_lost?: number
          games_won?: number
          id?: string
          last_recalculated_at?: string
          losses?: number
          matches_played?: number
          no_shows?: number
          points?: number
          rank?: number | null
          season_id: string
          sessions_attended?: number
          sessions_eligible?: number
          sets_lost?: number
          sets_won?: number
          tiebreak_seed?: number | null
          updated_at?: string
          user_id: string
          wins?: number
        }
        Update: {
          created_at?: string
          draws?: number
          games_lost?: number
          games_won?: number
          id?: string
          last_recalculated_at?: string
          losses?: number
          matches_played?: number
          no_shows?: number
          points?: number
          rank?: number | null
          season_id?: string
          sessions_attended?: number
          sessions_eligible?: number
          sets_lost?: number
          sets_won?: number
          tiebreak_seed?: number | null
          updated_at?: string
          user_id?: string
          wins?: number
        }
        Relationships: [
          {
            foreignKeyName: "season_rankings_season_id_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "seasons"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "season_rankings_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      seasons: {
        Row: {
          cancelled_at: string | null
          cancelled_reason: string | null
          closed_at: string | null
          created_at: string
          currency: string
          end_date: string
          entry_fee_cents: number
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_standings: Json | null
          id: string
          league_id: string
          name: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          rules: Json
          rules_locked_at: string | null
          start_date: string
          status: Database["public"]["Enums"]["season_status"]
          updated_at: string
          version: number
        }
        Insert: {
          cancelled_at?: string | null
          cancelled_reason?: string | null
          closed_at?: string | null
          created_at?: string
          currency?: string
          end_date: string
          entry_fee_cents?: number
          entry_tax_mode?: Database["public"]["Enums"]["entry_tax_mode_enum"]
          fee_cap_cents_override?: number | null
          fee_flat_cents_override?: number | null
          fee_payer?: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override?: number | null
          final_standings?: Json | null
          id?: string
          league_id: string
          name: string
          payout_timing?: Database["public"]["Enums"]["payout_timing_enum"]
          refund_cutoff_at?: string | null
          refund_partial_bps?: number | null
          refund_policy_kind?: Database["public"]["Enums"]["refund_policy_kind_enum"]
          rules?: Json
          rules_locked_at?: string | null
          start_date: string
          status?: Database["public"]["Enums"]["season_status"]
          updated_at?: string
          version?: number
        }
        Update: {
          cancelled_at?: string | null
          cancelled_reason?: string | null
          closed_at?: string | null
          created_at?: string
          currency?: string
          end_date?: string
          entry_fee_cents?: number
          entry_tax_mode?: Database["public"]["Enums"]["entry_tax_mode_enum"]
          fee_cap_cents_override?: number | null
          fee_flat_cents_override?: number | null
          fee_payer?: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override?: number | null
          final_standings?: Json | null
          id?: string
          league_id?: string
          name?: string
          payout_timing?: Database["public"]["Enums"]["payout_timing_enum"]
          refund_cutoff_at?: string | null
          refund_partial_bps?: number | null
          refund_policy_kind?: Database["public"]["Enums"]["refund_policy_kind_enum"]
          rules?: Json
          rules_locked_at?: string | null
          start_date?: string
          status?: Database["public"]["Enums"]["season_status"]
          updated_at?: string
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "seasons_league_id_fkey"
            columns: ["league_id"]
            isOneToOne: false
            referencedRelation: "leagues"
            referencedColumns: ["id"]
          },
        ]
      }
      session_attendance: {
        Row: {
          attended: boolean | null
          created_at: string
          id: string
          marked_at: string | null
          marked_by: string | null
          notes: string | null
          registration_id: string
          session_id: string
        }
        Insert: {
          attended?: boolean | null
          created_at?: string
          id?: string
          marked_at?: string | null
          marked_by?: string | null
          notes?: string | null
          registration_id: string
          session_id: string
        }
        Update: {
          attended?: boolean | null
          created_at?: string
          id?: string
          marked_at?: string | null
          marked_by?: string | null
          notes?: string | null
          registration_id?: string
          session_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "session_attendance_marked_by_fkey"
            columns: ["marked_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_attendance_registration_id_fkey"
            columns: ["registration_id"]
            isOneToOne: false
            referencedRelation: "program_registration"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_attendance_session_id_fkey"
            columns: ["session_id"]
            isOneToOne: false
            referencedRelation: "program_session"
            referencedColumns: ["id"]
          },
        ]
      }
      session_courts: {
        Row: {
          court_id: string
          session_id: string
        }
        Insert: {
          court_id: string
          session_id: string
        }
        Update: {
          court_id?: string
          session_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "session_courts_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_courts_session_id_fkey"
            columns: ["session_id"]
            isOneToOne: false
            referencedRelation: "sessions"
            referencedColumns: ["id"]
          },
        ]
      }
      session_match_scores: {
        Row: {
          created_at: string
          id: string
          outcome_team: Database["public"]["Enums"]["pairing_team"] | null
          rejection_reason: string | null
          retired_team: Database["public"]["Enums"]["pairing_team"] | null
          score: string
          session_match_id: string
          status: Database["public"]["Enums"]["score_validation_status"]
          submitted_by: string
          validated_at: string | null
          validated_by: string | null
          walkover_team: Database["public"]["Enums"]["pairing_team"] | null
        }
        Insert: {
          created_at?: string
          id?: string
          outcome_team?: Database["public"]["Enums"]["pairing_team"] | null
          rejection_reason?: string | null
          retired_team?: Database["public"]["Enums"]["pairing_team"] | null
          score: string
          session_match_id: string
          status?: Database["public"]["Enums"]["score_validation_status"]
          submitted_by: string
          validated_at?: string | null
          validated_by?: string | null
          walkover_team?: Database["public"]["Enums"]["pairing_team"] | null
        }
        Update: {
          created_at?: string
          id?: string
          outcome_team?: Database["public"]["Enums"]["pairing_team"] | null
          rejection_reason?: string | null
          retired_team?: Database["public"]["Enums"]["pairing_team"] | null
          score?: string
          session_match_id?: string
          status?: Database["public"]["Enums"]["score_validation_status"]
          submitted_by?: string
          validated_at?: string | null
          validated_by?: string | null
          walkover_team?: Database["public"]["Enums"]["pairing_team"] | null
        }
        Relationships: [
          {
            foreignKeyName: "session_match_scores_session_match_id_fkey"
            columns: ["session_match_id"]
            isOneToOne: false
            referencedRelation: "session_matches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_match_scores_submitted_by_fkey"
            columns: ["submitted_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_match_scores_validated_by_fkey"
            columns: ["validated_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      session_matches: {
        Row: {
          court_id: string | null
          court_label: string | null
          created_at: string
          format: Database["public"]["Enums"]["entry_format"]
          id: string
          is_drill: boolean
          is_three_player: boolean
          locked: boolean
          match_id: string | null
          played_at: string | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          session_id: string
          status: Database["public"]["Enums"]["session_match_status"]
          team_a_user_ids: string[]
          team_b_user_ids: string[]
          updated_at: string
          version: number
          winner_team: Database["public"]["Enums"]["pairing_team"] | null
        }
        Insert: {
          court_id?: string | null
          court_label?: string | null
          created_at?: string
          format?: Database["public"]["Enums"]["entry_format"]
          id?: string
          is_drill?: boolean
          is_three_player?: boolean
          locked?: boolean
          match_id?: string | null
          played_at?: string | null
          round_number?: number
          scheduled_at?: string | null
          score?: string | null
          session_id: string
          status?: Database["public"]["Enums"]["session_match_status"]
          team_a_user_ids: string[]
          team_b_user_ids: string[]
          updated_at?: string
          version?: number
          winner_team?: Database["public"]["Enums"]["pairing_team"] | null
        }
        Update: {
          court_id?: string | null
          court_label?: string | null
          created_at?: string
          format?: Database["public"]["Enums"]["entry_format"]
          id?: string
          is_drill?: boolean
          is_three_player?: boolean
          locked?: boolean
          match_id?: string | null
          played_at?: string | null
          round_number?: number
          scheduled_at?: string | null
          score?: string | null
          session_id?: string
          status?: Database["public"]["Enums"]["session_match_status"]
          team_a_user_ids?: string[]
          team_b_user_ids?: string[]
          updated_at?: string
          version?: number
          winner_team?: Database["public"]["Enums"]["pairing_team"] | null
        }
        Relationships: [
          {
            foreignKeyName: "session_matches_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_matches_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: true
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_matches_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: true
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "session_matches_session_id_fkey"
            columns: ["session_id"]
            isOneToOne: false
            referencedRelation: "sessions"
            referencedColumns: ["id"]
          },
        ]
      }
      session_presence: {
        Row: {
          created_at: string
          guest_invited_by: string | null
          id: string
          is_guest: boolean
          preferred_partner_id: string | null
          responded_at: string | null
          session_id: string
          status: Database["public"]["Enums"]["session_presence_status"]
          updated_at: string
          user_id: string
          version: number
          waitlist_position: number | null
        }
        Insert: {
          created_at?: string
          guest_invited_by?: string | null
          id?: string
          is_guest?: boolean
          preferred_partner_id?: string | null
          responded_at?: string | null
          session_id: string
          status?: Database["public"]["Enums"]["session_presence_status"]
          updated_at?: string
          user_id: string
          version?: number
          waitlist_position?: number | null
        }
        Update: {
          created_at?: string
          guest_invited_by?: string | null
          id?: string
          is_guest?: boolean
          preferred_partner_id?: string | null
          responded_at?: string | null
          session_id?: string
          status?: Database["public"]["Enums"]["session_presence_status"]
          updated_at?: string
          user_id?: string
          version?: number
          waitlist_position?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "session_presence_guest_invited_by_fkey"
            columns: ["guest_invited_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_presence_preferred_partner_id_fkey"
            columns: ["preferred_partner_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_presence_session_id_fkey"
            columns: ["session_id"]
            isOneToOne: false
            referencedRelation: "sessions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_presence_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      sessions: {
        Row: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        Insert: {
          allow_guests?: boolean
          cancelled_at?: string | null
          cancelled_reason?: string | null
          capacity?: number | null
          completed_at?: string | null
          confirm_reminder_sent_at?: string | null
          confirmation_deadline_at?: string | null
          created_at?: string
          duration_minutes?: number
          facility_id?: string | null
          formats_allowed?: Database["public"]["Enums"]["entry_format"][]
          id?: string
          match_format?: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode?: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode?: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at?: string | null
          points_per_game?: number | null
          published_at?: string | null
          rounds?: number
          scheduled_at: string
          season_id: string
          sheet_published_at?: string | null
          status?: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at?: string
          venue_name?: string | null
          version?: number
        }
        Update: {
          allow_guests?: boolean
          cancelled_at?: string | null
          cancelled_reason?: string | null
          capacity?: number | null
          completed_at?: string | null
          confirm_reminder_sent_at?: string | null
          confirmation_deadline_at?: string | null
          created_at?: string
          duration_minutes?: number
          facility_id?: string | null
          formats_allowed?: Database["public"]["Enums"]["entry_format"][]
          id?: string
          match_format?: Database["public"]["Enums"]["match_format"] | null
          name?: string
          odd_cardinality_mode?: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode?: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at?: string | null
          points_per_game?: number | null
          published_at?: string | null
          rounds?: number
          scheduled_at?: string
          season_id?: string
          sheet_published_at?: string | null
          status?: Database["public"]["Enums"]["session_status"]
          timezone?: string
          updated_at?: string
          venue_name?: string | null
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "sessions_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "sessions_season_id_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "seasons"
            referencedColumns: ["id"]
          },
        ]
      }
      shared_contact: {
        Row: {
          created_at: string
          device_contact_id: string | null
          email: string | null
          id: string
          list_id: string
          name: string
          notes: string | null
          phone: string | null
          source: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          device_contact_id?: string | null
          email?: string | null
          id?: string
          list_id: string
          name: string
          notes?: string | null
          phone?: string | null
          source?: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          device_contact_id?: string | null
          email?: string | null
          id?: string
          list_id?: string
          name?: string
          notes?: string | null
          phone?: string | null
          source?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "shared_contact_list_id_fkey"
            columns: ["list_id"]
            isOneToOne: false
            referencedRelation: "shared_contact_list"
            referencedColumns: ["id"]
          },
        ]
      }
      shared_contact_list: {
        Row: {
          contact_count: number
          created_at: string
          description: string | null
          id: string
          name: string
          player_id: string
          updated_at: string
        }
        Insert: {
          contact_count?: number
          created_at?: string
          description?: string | null
          id?: string
          name: string
          player_id: string
          updated_at?: string
        }
        Update: {
          contact_count?: number
          created_at?: string
          description?: string | null
          id?: string
          name?: string
          player_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "shared_contact_list_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      sport: {
        Row: {
          attributes: Json | null
          created_at: string
          description: string | null
          display_name: string
          icon_url: string | null
          id: string
          is_active: boolean
          name: string
          slug: string
          updated_at: string
        }
        Insert: {
          attributes?: Json | null
          created_at?: string
          description?: string | null
          display_name: string
          icon_url?: string | null
          id?: string
          is_active?: boolean
          name: string
          slug: string
          updated_at?: string
        }
        Update: {
          attributes?: Json | null
          created_at?: string
          description?: string | null
          display_name?: string
          icon_url?: string | null
          id?: string
          is_active?: boolean
          name?: string
          slug?: string
          updated_at?: string
        }
        Relationships: []
      }
      summer_league_interest: {
        Row: {
          created_at: string
          id: string
          locale: string | null
          player_id: string
          source: string
        }
        Insert: {
          created_at?: string
          id?: string
          locale?: string | null
          player_id: string
          source?: string
        }
        Update: {
          created_at?: string
          id?: string
          locale?: string | null
          player_id?: string
          source?: string
        }
        Relationships: [
          {
            foreignKeyName: "summer_league_interest_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: true
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      tennis_survey_response: {
        Row: {
          answers: Json
          call_ok: boolean
          comment: string | null
          contact_consent: boolean
          created_at: string
          duration_seconds: number | null
          email: string | null
          email_normalized: string | null
          id: string
          ip_address: string | null
          locale: string | null
          referrer_host: string | null
          source: string | null
          survey_slug: string
          survey_version: number
          user_agent: string | null
          utm: Json | null
        }
        Insert: {
          answers: Json
          call_ok?: boolean
          comment?: string | null
          contact_consent?: boolean
          created_at?: string
          duration_seconds?: number | null
          email?: string | null
          email_normalized?: never
          id?: string
          ip_address?: string | null
          locale?: string | null
          referrer_host?: string | null
          source?: string | null
          survey_slug: string
          survey_version: number
          user_agent?: string | null
          utm?: Json | null
        }
        Update: {
          answers?: Json
          call_ok?: boolean
          comment?: string | null
          contact_consent?: boolean
          created_at?: string
          duration_seconds?: number | null
          email?: string | null
          email_normalized?: never
          id?: string
          ip_address?: string | null
          locale?: string | null
          referrer_host?: string | null
          source?: string | null
          survey_slug?: string
          survey_version?: number
          user_agent?: string | null
          utm?: Json | null
        }
        Relationships: []
      }
      tournament_closing_fanout_job: {
        Row: {
          attempts: number
          created_at: string
          id: number
          last_error: string | null
          last_player_id: string | null
          notified_count: number
          status: string
          tournament_id: string
          updated_at: string
        }
        Insert: {
          attempts?: number
          created_at?: string
          id?: never
          last_error?: string | null
          last_player_id?: string | null
          notified_count?: number
          status?: string
          tournament_id: string
          updated_at?: string
        }
        Update: {
          attempts?: number
          created_at?: string
          id?: never
          last_error?: string | null
          last_player_id?: string | null
          notified_count?: number
          status?: string
          tournament_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "tournament_closing_fanout_job_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_co_organizers: {
        Row: {
          added_at: string
          added_by: string
          tournament_id: string
          user_id: string
        }
        Insert: {
          added_at?: string
          added_by: string
          tournament_id: string
          user_id: string
        }
        Update: {
          added_at?: string
          added_by?: string
          tournament_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "tournament_co_organizers_added_by_fkey"
            columns: ["added_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_co_organizers_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_co_organizers_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_fanout_job: {
        Row: {
          attempts: number
          created_at: string
          id: number
          last_error: string | null
          last_player_id: string | null
          notified_count: number
          status: string
          tournament_id: string
          updated_at: string
        }
        Insert: {
          attempts?: number
          created_at?: string
          id?: never
          last_error?: string | null
          last_player_id?: string | null
          notified_count?: number
          status?: string
          tournament_id: string
          updated_at?: string
        }
        Update: {
          attempts?: number
          created_at?: string
          id?: never
          last_error?: string | null
          last_player_id?: string | null
          notified_count?: number
          status?: string
          tournament_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "tournament_fanout_job_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_invite_links: {
        Row: {
          created_at: string
          created_by: string
          expires_at: string | null
          id: string
          kind: string
          label: string | null
          max_uses: number | null
          revoked_at: string | null
          token: string
          tournament_id: string
          uses: number
        }
        Insert: {
          created_at?: string
          created_by: string
          expires_at?: string | null
          id?: string
          kind?: string
          label?: string | null
          max_uses?: number | null
          revoked_at?: string | null
          token: string
          tournament_id: string
          uses?: number
        }
        Update: {
          created_at?: string
          created_by?: string
          expires_at?: string | null
          id?: string
          kind?: string
          label?: string | null
          max_uses?: number | null
          revoked_at?: string | null
          token?: string
          tournament_id?: string
          uses?: number
        }
        Relationships: [
          {
            foreignKeyName: "tournament_invite_links_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_invite_links_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_match_scores: {
        Row: {
          created_at: string
          id: string
          outcome_team: Database["public"]["Enums"]["pairing_team"] | null
          rejection_reason: string | null
          retired_team: Database["public"]["Enums"]["pairing_team"] | null
          score: string
          status: Database["public"]["Enums"]["score_validation_status"]
          submitted_by: string
          tournament_match_id: string
          validated_at: string | null
          validated_by: string | null
          walkover_team: Database["public"]["Enums"]["pairing_team"] | null
        }
        Insert: {
          created_at?: string
          id?: string
          outcome_team?: Database["public"]["Enums"]["pairing_team"] | null
          rejection_reason?: string | null
          retired_team?: Database["public"]["Enums"]["pairing_team"] | null
          score: string
          status?: Database["public"]["Enums"]["score_validation_status"]
          submitted_by: string
          tournament_match_id: string
          validated_at?: string | null
          validated_by?: string | null
          walkover_team?: Database["public"]["Enums"]["pairing_team"] | null
        }
        Update: {
          created_at?: string
          id?: string
          outcome_team?: Database["public"]["Enums"]["pairing_team"] | null
          rejection_reason?: string | null
          retired_team?: Database["public"]["Enums"]["pairing_team"] | null
          score?: string
          status?: Database["public"]["Enums"]["score_validation_status"]
          submitted_by?: string
          tournament_match_id?: string
          validated_at?: string | null
          validated_by?: string | null
          walkover_team?: Database["public"]["Enums"]["pairing_team"] | null
        }
        Relationships: [
          {
            foreignKeyName: "tournament_match_scores_submitted_by_fkey"
            columns: ["submitted_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_match_scores_tournament_match_id_fkey"
            columns: ["tournament_match_id"]
            isOneToOne: false
            referencedRelation: "tournament_matches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_match_scores_validated_by_fkey"
            columns: ["validated_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_matches: {
        Row: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }
        Insert: {
          bracket_side?: string
          court_id?: string | null
          created_at?: string
          deadline_nudge12_at?: string | null
          deadline_nudge48_at?: string | null
          deadline_override_at?: string | null
          id?: string
          loser_next_match_id?: string | null
          match_id?: string | null
          match_position: number
          next_match_id?: string | null
          next_match_slot?: number | null
          played_at?: string | null
          player1_is_bye?: boolean
          player1_registration_id?: string | null
          player2_is_bye?: boolean
          player2_registration_id?: string | null
          pool_number?: number | null
          round_number: number
          scheduled_at?: string | null
          score?: string | null
          status?: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at?: string
          version?: number
          winner_registration_id?: string | null
        }
        Update: {
          bracket_side?: string
          court_id?: string | null
          created_at?: string
          deadline_nudge12_at?: string | null
          deadline_nudge48_at?: string | null
          deadline_override_at?: string | null
          id?: string
          loser_next_match_id?: string | null
          match_id?: string | null
          match_position?: number
          next_match_id?: string | null
          next_match_slot?: number | null
          played_at?: string | null
          player1_is_bye?: boolean
          player1_registration_id?: string | null
          player2_is_bye?: boolean
          player2_registration_id?: string | null
          pool_number?: number | null
          round_number?: number
          scheduled_at?: string | null
          score?: string | null
          status?: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id?: string
          updated_at?: string
          version?: number
          winner_registration_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "tournament_matches_court_id_fkey"
            columns: ["court_id"]
            isOneToOne: false
            referencedRelation: "court"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_matches_loser_next_match_id_fkey"
            columns: ["loser_next_match_id"]
            isOneToOne: false
            referencedRelation: "tournament_matches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_matches_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: true
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_matches_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: true
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "tournament_matches_next_match_id_fkey"
            columns: ["next_match_id"]
            isOneToOne: false
            referencedRelation: "tournament_matches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_matches_player1_registration_id_fkey"
            columns: ["player1_registration_id"]
            isOneToOne: false
            referencedRelation: "tournament_registrations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_matches_player2_registration_id_fkey"
            columns: ["player2_registration_id"]
            isOneToOne: false
            referencedRelation: "tournament_registrations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_matches_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_matches_winner_registration_id_fkey"
            columns: ["winner_registration_id"]
            isOneToOne: false
            referencedRelation: "tournament_registrations"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_phase_availability: {
        Row: {
          bracket_side: string
          grid_snapshot: Json
          hours_in_window: number
          outcome: string
          player_id: string
          responded_at: string
          round_number: number
          tournament_id: string
        }
        Insert: {
          bracket_side: string
          grid_snapshot: Json
          hours_in_window: number
          outcome: string
          player_id: string
          responded_at?: string
          round_number: number
          tournament_id: string
        }
        Update: {
          bracket_side?: string
          grid_snapshot?: Json
          hours_in_window?: number
          outcome?: string
          player_id?: string
          responded_at?: string
          round_number?: number
          tournament_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "tournament_phase_availability_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_ranking_points: {
        Row: {
          board: string
          computed_at: string
          earned_at: string
          id: string
          level_bucket: string | null
          multiplier: number
          placement: string
          points: number
          registration_id: string
          season_id: string
          sport_id: string
          tournament_id: string
          user_id: string
        }
        Insert: {
          board?: string
          computed_at?: string
          earned_at?: string
          id?: string
          level_bucket?: string | null
          multiplier: number
          placement: string
          points: number
          registration_id: string
          season_id: string
          sport_id: string
          tournament_id: string
          user_id: string
        }
        Update: {
          board?: string
          computed_at?: string
          earned_at?: string
          id?: string
          level_bucket?: string | null
          multiplier?: number
          placement?: string
          points?: number
          registration_id?: string
          season_id?: string
          sport_id?: string
          tournament_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "tournament_ranking_points_registration_id_fkey"
            columns: ["registration_id"]
            isOneToOne: false
            referencedRelation: "tournament_registrations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_ranking_points_season_id_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "ranking_season"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_ranking_points_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_ranking_points_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_ranking_points_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_registrations: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          bracket_position?: number | null
          created_at?: string
          forfeited_at?: string | null
          id?: string
          invited_by?: string | null
          notes?: string | null
          partner_user_id?: string | null
          partnership_id?: string | null
          registered_at?: string
          seed_rank?: number | null
          self_declared_rank?: number | null
          status?: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at?: string | null
          terms_version?: number | null
          tournament_id: string
          updated_at?: string
          user_id: string
          version?: number
          withdrawn_at?: string | null
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          bracket_position?: number | null
          created_at?: string
          forfeited_at?: string | null
          id?: string
          invited_by?: string | null
          notes?: string | null
          partner_user_id?: string | null
          partnership_id?: string | null
          registered_at?: string
          seed_rank?: number | null
          self_declared_rank?: number | null
          status?: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at?: string | null
          terms_version?: number | null
          tournament_id?: string
          updated_at?: string
          user_id?: string
          version?: number
          withdrawn_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "tournament_registrations_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_registrations_invited_by_fkey"
            columns: ["invited_by"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_registrations_partner_user_id_fkey"
            columns: ["partner_user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_registrations_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_registrations_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_round_deadlines: {
        Row: {
          bracket_side: string
          created_at: string
          deadline_at: string
          round_number: number
          tournament_id: string
          updated_at: string
        }
        Insert: {
          bracket_side?: string
          created_at?: string
          deadline_at: string
          round_number: number
          tournament_id: string
          updated_at?: string
        }
        Update: {
          bracket_side?: string
          created_at?: string
          deadline_at?: string
          round_number?: number
          tournament_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "tournament_round_deadlines_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
        ]
      }
      tournament_waitlist: {
        Row: {
          id: string
          joined_at: string
          partner_user_id: string | null
          position: number
          promoted_at: string | null
          tournament_id: string
          user_id: string
        }
        Insert: {
          id?: string
          joined_at?: string
          partner_user_id?: string | null
          position: number
          promoted_at?: string | null
          tournament_id: string
          user_id: string
        }
        Update: {
          id?: string
          joined_at?: string
          partner_user_id?: string | null
          position?: number
          promoted_at?: string | null
          tournament_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "tournament_waitlist_partner_user_id_fkey"
            columns: ["partner_user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_waitlist_tournament_id_fkey"
            columns: ["tournament_id"]
            isOneToOne: false
            referencedRelation: "tournaments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournament_waitlist_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
      tournaments: {
        Row: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        Insert: {
          archived_at?: string | null
          bracket_locked_at?: string | null
          bracket_type?: Database["public"]["Enums"]["bracket_type"]
          cancelled_at?: string | null
          cancelled_reason?: string | null
          categories?: string[]
          city?: string | null
          completed_at?: string | null
          created_at?: string
          currency?: string
          description?: string | null
          draw_nudged_at?: string | null
          end_date: string
          entry_fee_cents?: number
          entry_format?: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode?: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id?: string | null
          fee_cap_cents_override?: number | null
          fee_flat_cents_override?: number | null
          fee_payer?: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override?: number | null
          final_set_tiebreak?: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set?: number
          id?: string
          knockout_nudged_at?: string | null
          latitude?: number | null
          level?: string | null
          logo_url?: string | null
          longitude?: number | null
          market_id?: string | null
          match_format?: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating?: number | null
          max_seeds?: number
          min_availability_hours?: number | null
          min_rating?: number | null
          min_reputation?: number | null
          name: string
          network_id?: string | null
          organizer_display_name?: string | null
          organizer_id: string
          payout_timing?: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game?: number | null
          pool_size?: number | null
          prize_is_prorated?: boolean
          prize_money_cents?: number | null
          prize_top_share_bps?: number | null
          qualifiers_per_pool?: number | null
          ranking_draw_size?: number | null
          ranking_multiplier?: number | null
          ranking_points_ceiling?: number | null
          refund_cutoff_at?: string | null
          refund_partial_bps?: number | null
          refund_policy_kind?: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at?: string | null
          registration_mode?: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at?: string | null
          rules?: string | null
          scheduling_funnel_enabled?: boolean
          seeding_enabled?: boolean
          seeding_mode?: string
          sport_id: string
          start_date: string
          status?: Database["public"]["Enums"]["tournament_status"]
          surface?: string | null
          updated_at?: string
          venue_address?: string | null
          venue_name?: string | null
          version?: number
          visibility?: Database["public"]["Enums"]["tournament_visibility"]
        }
        Update: {
          archived_at?: string | null
          bracket_locked_at?: string | null
          bracket_type?: Database["public"]["Enums"]["bracket_type"]
          cancelled_at?: string | null
          cancelled_reason?: string | null
          categories?: string[]
          city?: string | null
          completed_at?: string | null
          created_at?: string
          currency?: string
          description?: string | null
          draw_nudged_at?: string | null
          end_date?: string
          entry_fee_cents?: number
          entry_format?: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode?: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id?: string | null
          fee_cap_cents_override?: number | null
          fee_flat_cents_override?: number | null
          fee_payer?: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override?: number | null
          final_set_tiebreak?: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set?: number
          id?: string
          knockout_nudged_at?: string | null
          latitude?: number | null
          level?: string | null
          logo_url?: string | null
          longitude?: number | null
          market_id?: string | null
          match_format?: Database["public"]["Enums"]["match_format"]
          max_participants?: number
          max_rating?: number | null
          max_seeds?: number
          min_availability_hours?: number | null
          min_rating?: number | null
          min_reputation?: number | null
          name?: string
          network_id?: string | null
          organizer_display_name?: string | null
          organizer_id?: string
          payout_timing?: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game?: number | null
          pool_size?: number | null
          prize_is_prorated?: boolean
          prize_money_cents?: number | null
          prize_top_share_bps?: number | null
          qualifiers_per_pool?: number | null
          ranking_draw_size?: number | null
          ranking_multiplier?: number | null
          ranking_points_ceiling?: number | null
          refund_cutoff_at?: string | null
          refund_partial_bps?: number | null
          refund_policy_kind?: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at?: string | null
          registration_mode?: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at?: string | null
          rules?: string | null
          scheduling_funnel_enabled?: boolean
          seeding_enabled?: boolean
          seeding_mode?: string
          sport_id?: string
          start_date?: string
          status?: Database["public"]["Enums"]["tournament_status"]
          surface?: string | null
          updated_at?: string
          venue_address?: string | null
          venue_name?: string | null
          version?: number
          visibility?: Database["public"]["Enums"]["tournament_visibility"]
        }
        Relationships: [
          {
            foreignKeyName: "tournaments_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournaments_market_id_fkey"
            columns: ["market_id"]
            isOneToOne: false
            referencedRelation: "market"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournaments_network_id_fkey"
            columns: ["network_id"]
            isOneToOne: false
            referencedRelation: "network"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournaments_organizer_id_fkey"
            columns: ["organizer_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tournaments_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
      us_market_signup: {
        Row: {
          answer: string | null
          availability: Json
          city: string
          created_at: string
          email: string
          email_normalized: string | null
          features: Json | null
          find_methods: string[] | null
          first_name: string
          format: string
          id: string
          invite_copied_at: string | null
          ip_address: string | null
          level: number
          locale: string | null
          notify: boolean | null
          organizer: string | null
          play_frequency: string | null
          postal_code: string
          referrer_host: string | null
          updated_at: string
          user_agent: string | null
          utm: Json | null
        }
        Insert: {
          answer?: string | null
          availability?: Json
          city: string
          created_at?: string
          email: string
          email_normalized?: never
          features?: Json | null
          find_methods?: string[] | null
          first_name: string
          format: string
          id?: string
          invite_copied_at?: string | null
          ip_address?: string | null
          level: number
          locale?: string | null
          notify?: boolean | null
          organizer?: string | null
          play_frequency?: string | null
          postal_code: string
          referrer_host?: string | null
          updated_at?: string
          user_agent?: string | null
          utm?: Json | null
        }
        Update: {
          answer?: string | null
          availability?: Json
          city?: string
          created_at?: string
          email?: string
          email_normalized?: never
          features?: Json | null
          find_methods?: string[] | null
          first_name?: string
          format?: string
          id?: string
          invite_copied_at?: string | null
          ip_address?: string | null
          level?: number
          locale?: string | null
          notify?: boolean | null
          organizer?: string | null
          play_frequency?: string | null
          postal_code?: string
          referrer_host?: string | null
          updated_at?: string
          user_agent?: string | null
          utm?: Json | null
        }
        Relationships: []
      }
      utm_campaign: {
        Row: {
          archived_at: string | null
          created_at: string
          created_by: string | null
          description: string | null
          display_name: string
          id: string
          is_active: boolean
          slug: string
        }
        Insert: {
          archived_at?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          display_name: string
          id?: string
          is_active?: boolean
          slug: string
        }
        Update: {
          archived_at?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          display_name?: string
          id?: string
          is_active?: boolean
          slug?: string
        }
        Relationships: [
          {
            foreignKeyName: "utm_campaign_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      waitlist_signup: {
        Row: {
          created_at: string | null
          email: string
          id: number
          ip_address: string | null
          location: string | null
          name: string
          phone: string | null
        }
        Insert: {
          created_at?: string | null
          email: string
          id?: never
          ip_address?: string | null
          location?: string | null
          name: string
          phone?: string | null
        }
        Update: {
          created_at?: string | null
          email?: string
          id?: never
          ip_address?: string | null
          location?: string | null
          name?: string
          phone?: string | null
        }
        Relationships: []
      }
      web_join: {
        Row: {
          created_at: string
          match_id: string
          player_id: string
        }
        Insert: {
          created_at?: string
          match_id: string
          player_id: string
        }
        Update: {
          created_at?: string
          match_id?: string
          player_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "web_join_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "match"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "web_join_match_id_fkey"
            columns: ["match_id"]
            isOneToOne: false
            referencedRelation: "qualifying_played_game"
            referencedColumns: ["match_id"]
          },
          {
            foreignKeyName: "web_join_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      delivery_attempt_24h_summary: {
        Row: {
          attempt_count: number | null
          channel: Database["public"]["Enums"]["delivery_channel_enum"] | null
          last_attempt_at: string | null
          notification_type:
            | Database["public"]["Enums"]["notification_type_enum"]
            | null
          status: Database["public"]["Enums"]["delivery_status_enum"] | null
        }
        Relationships: []
      }
      discovery_push_outcome: {
        Row: {
          acted_at: string | null
          converted: boolean | null
          match_id: string | null
          notification_id: string | null
          opened: boolean | null
          participant_status:
            | Database["public"]["Enums"]["match_participant_status_enum"]
            | null
          push_type:
            | Database["public"]["Enums"]["notification_type_enum"]
            | null
          pushed_at: string | null
          user_id: string | null
        }
        Relationships: [
          {
            foreignKeyName: "notification_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profile"
            referencedColumns: ["id"]
          },
        ]
      }
      qualifying_played_game: {
        Row: {
          facility_id: string | null
          format: Database["public"]["Enums"]["match_format_enum"] | null
          match_date: string | null
          match_id: string | null
          player_id: string | null
          score: number | null
          sport_id: string | null
          team_number: number | null
        }
        Relationships: [
          {
            foreignKeyName: "match_facility_id_fkey"
            columns: ["facility_id"]
            isOneToOne: false
            referencedRelation: "facility"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_participant_player_id_fkey"
            columns: ["player_id"]
            isOneToOne: false
            referencedRelation: "player"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "match_sport_id_fkey"
            columns: ["sport_id"]
            isOneToOne: false
            referencedRelation: "sport"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Functions: {
      _lt_assign_seed_ranks: {
        Args: { p_order: string[]; p_tournament_id: string }
        Returns: undefined
      }
      _lt_compute_bracket: {
        Args: { p_seeded_regs: string[]; p_size: number }
        Returns: {
          is_phantom: boolean
          match_position: number
          player1_is_bye: boolean
          player1_registration_id: string
          player2_is_bye: boolean
          player2_registration_id: string
          round_number: number
          status: Database["public"]["Enums"]["tournament_match_status"]
          winner_registration_id: string
        }[]
      }
      _lt_compute_pool_assignment: {
        Args: { p_pool_size: number; p_regs: string[] }
        Returns: {
          pool_number: number
          registration_id: string
          seed_idx: number
        }[]
      }
      _lt_rank_pool_group: {
        Args: { p_level: number; p_regs: string[]; p_tournament_id: string }
        Returns: string[]
      }
      _lt_seed_default_deadlines: {
        Args: {
          p_from: string
          p_rounds: number
          p_side: string
          p_to: string
          p_tournament_id: string
        }
        Returns: undefined
      }
      _lt_stamp_seed_ranks: {
        Args: { p_tournament_id: string }
        Returns: string[]
      }
      accept_match_time_suggestion: {
        Args: { p_suggestion_id: string }
        Returns: Json
      }
      accept_policy_consent: {
        Args: { p_policy_type: string; p_version: number }
        Returns: {
          accepted_at: string
          created_at: string
          id: string
          player_id: string
          policy_type: string
          updated_at: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "player_consent"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      accept_rebuttal_score: {
        Args: { p_match_result_id: string; p_player_id: string }
        Returns: boolean
      }
      account_deletion_blockers: { Args: { p_user_id: string }; Returns: Json }
      account_deletion_plan: { Args: { p_user_id?: string }; Returns: Json }
      admin_certify_network: {
        Args: {
          p_is_certified: boolean
          p_network_id: string
          p_notes?: string
        }
        Returns: Json
      }
      admin_certify_organizer: {
        Args: { p_is_certified: boolean; p_notes?: string; p_player_id: string }
        Returns: Json
      }
      admin_clear_rating_ceiling: {
        Args: { p_player_id: string; p_reason: string; p_sport_id: string }
        Returns: number
      }
      admin_delete_network: {
        Args: { p_network_id: string; p_reason?: string }
        Returns: Json
      }
      admin_export_players: {
        Args: { p_format: string; p_player_ids: string[] }
        Returns: {
          created_at: string
          email: string
          first_name: string
          id: string
          last_active_at: string
          last_name: string
          status: string
        }[]
      }
      admin_lift_suspensions: {
        Args: { p_player_ids: string[]; p_reason?: string }
        Returns: number
      }
      admin_players: {
        Args: {
          p_ascending?: boolean
          p_joined_from?: string
          p_joined_to?: string
          p_limit?: number
          p_offset?: number
          p_player_id?: string
          p_search?: string
          p_sort?: string
        }
        Returns: {
          birth_date: string
          city: string
          country: string
          created_at: string
          display_name: string
          email: string
          first_name: string
          gender: string
          id: string
          last_active_at: string
          last_name: string
          onboarding_completed: boolean
          phone: string
          playing_hand: string
          profile_picture_url: string
          total_count: number
          updated_at: string
        }[]
      }
      admin_preview_suspension: {
        Args: { p_player_ids: string[] }
        Returns: Json
      }
      admin_profiles: {
        Args: never
        Returns: {
          account_status: Database["public"]["Enums"]["account_status"] | null
          acquisition_channel: string | null
          bio: string | null
          birth_date: string | null
          created_at: string | null
          display_name: string | null
          email: string
          email_status: string
          email_verified: boolean | null
          first_name: string | null
          id: string
          is_active: boolean | null
          is_demo: boolean
          is_house_organizer: boolean
          last_active_at: string | null
          last_availability_refresh_sent_at: string | null
          last_morning_digest_sent_at: string | null
          last_name: string | null
          onboarding_completed: boolean | null
          phone: string | null
          phone_verified: boolean | null
          preferred_locale: Database["public"]["Enums"]["locale_enum"] | null
          profile_picture_url: string | null
          referral_code: string | null
          referral_invitation_type: string | null
          referral_target_id: string | null
          referred_by: string | null
          updated_at: string | null
          utm_campaign: string | null
          utm_content: string | null
          utm_medium: string | null
          utm_source: string | null
          utm_term: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "profile"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      admin_suspend_players: {
        Args: {
          p_ends_at?: string
          p_internal_note?: string
          p_player_ids: string[]
          p_player_message?: string
          p_reason_code: string
        }
        Returns: Json
      }
      admin_unblock_signup: { Args: { p_email: string }; Returns: boolean }
      announcement_reaches: {
        Args: {
          p_conversation_id: string
          p_metadata: Json
          p_player_id: string
        }
        Returns: boolean
      }
      anonymize_account: { Args: { p_user_id: string }; Returns: Json }
      approve_community_member: {
        Args: {
          p_approver_id?: string
          p_community_id: string
          p_member_id: string
        }
        Returns: boolean
      }
      archive_utm_campaign: { Args: { p_id: string }; Returns: undefined }
      assert_caller_plays_sport: {
        Args: { p_sport_id: string }
        Returns: undefined
      }
      attribute_referral: {
        Args: {
          p_invitation_type?: string
          p_new_player_email?: string
          p_new_player_id: string
          p_referral_code: string
          p_target_id?: string
        }
        Returns: Json
      }
      auto_confirm_expired_scores: { Args: never; Returns: number }
      award_tournament_ranking_points: {
        Args: { p_tournament_id: string }
        Returns: undefined
      }
      calculate_reputation_tier: {
        Args: { min_events?: number; score: number; total_events: number }
        Returns: Database["public"]["Enums"]["reputation_tier"]
      }
      check_community_access: {
        Args: { p_community_id: string; p_player_id?: string }
        Returns: {
          access_reason: string
          can_access: boolean
          has_active_moderator: boolean
          is_member: boolean
          is_public: boolean
          membership_role: string
          membership_status: string
        }[]
      }
      check_in_to_match: {
        Args: { p_latitude?: number; p_longitude?: number; p_match_id: string }
        Returns: Json
      }
      check_peer_verification_threshold: {
        Args: { p_player_id: string; p_sport_id: string; p_threshold?: number }
        Returns: {
          average_rating: number
          peer_count: number
          recommended_rating_score_id: string
          should_create_verified: boolean
        }[]
      }
      check_player_meets_community_rating: {
        Args: { p_community_id: string; p_player_id: string }
        Returns: {
          meets_requirement: boolean
          min_rating_label: string
          player_rating_label: string
          reason: string
        }[]
      }
      check_postal_code_coverage: {
        Args: { p_latitude: number; p_longitude: number; p_radius_km?: number }
        Returns: boolean
      }
      claim_notification_email_slot: {
        Args: { p_min_interval: string; p_scope_key: string; p_user_id: string }
        Returns: boolean
      }
      clear_active_conversation: {
        Args: { p_conversation_id: string }
        Returns: undefined
      }
      complete_onboarding: { Args: { p_player_id?: string }; Returns: Json }
      compute_entry_tax_cents: {
        Args: {
          p_entry_cents: number
          p_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
        }
        Returns: number
      }
      compute_fee_tax_cents: { Args: { p_fee_cents: number }; Returns: number }
      compute_service_fee_cents: {
        Args: {
          p_cap_cents: number
          p_entry_cents: number
          p_flat_cents: number
          p_pct_bps: number
        }
        Returns: number
      }
      confirm_match_score: {
        Args: { p_match_result_id: string; p_player_id: string }
        Returns: boolean
      }
      contest_match_result: {
        Args: { p_match_id: string }
        Returns: {
          confirmation_deadline: string | null
          confirmed_by: string | null
          created_at: string | null
          dispute_reason: string | null
          disputed: boolean | null
          id: string
          is_verified: boolean | null
          match_id: string
          rebuttal_deadline: string | null
          rebuttal_sets: Json | null
          rebuttal_submitted_at: string | null
          rebuttal_submitted_by: string | null
          rebuttal_team1_score: number | null
          rebuttal_team2_score: number | null
          rebuttal_winning_team: number | null
          submitted_by: string | null
          team1_score: number | null
          team2_score: number | null
          updated_at: string | null
          verified_at: string | null
          winning_team: number | null
        }
        SetofOptions: {
          from: "*"
          to: "match_result"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      count_announcement_audience: {
        Args: { p_language?: string; p_market_id?: string; p_sport_id?: string }
        Returns: number
      }
      count_auto_invite_candidates_for_slot: {
        Args: {
          p_end_time: string
          p_expectation?: Database["public"]["Enums"]["match_type_enum"]
          p_facility_id: string
          p_gender?: Database["public"]["Enums"]["gender_enum"]
          p_host_id: string
          p_match_date: string
          p_sport_id: string
          p_start_time: string
        }
        Returns: number
      }
      count_available_courts_nearby: {
        Args: {
          p_latitude: number
          p_longitude: number
          p_max_distance_km?: number
          p_sport_ids: string[]
        }
        Returns: number
      }
      count_checkin_window_committed_matches: {
        Args: { p_player_id: string; p_sport_id?: string; p_today: string }
        Returns: number
      }
      count_current_level_proofs: {
        Args: { p_player_rating_score_id: string }
        Returns: number
      }
      count_player_sessions_for_week: {
        Args: { p_player_id: string; p_sport_id?: string; p_week_start: string }
        Returns: number
      }
      count_valid_proofs_for_level: {
        Args: {
          p_player_rating_score_id: string
          p_target_rating_score_id: string
        }
        Returns: number
      }
      create_casual_match: {
        Args: {
          p_duration_minutes?: number
          p_facility_id?: string
          p_format?: Database["public"]["Enums"]["match_format_enum"]
          p_location_name?: string
          p_option_index?: number
          p_player_ids: string[]
          p_slot_start: string
          p_source_message_id?: string
          p_sport_id: string
        }
        Returns: string
      }
      create_utm_campaign: {
        Args: { p_description?: string; p_display_name: string; p_slug: string }
        Returns: string
      }
      create_weekly_match: {
        Args: {
          p_court_status: string
          p_duration: Database["public"]["Enums"]["match_duration_enum"]
          p_end: string
          p_facility_address: string
          p_facility_id: string
          p_facility_name: string
          p_location_type: string
          p_match_date: string
          p_match_type: Database["public"]["Enums"]["match_type_enum"]
          p_min_rating_score_id: string
          p_player_id: string
          p_sport_id: string
          p_start: string
          p_tz: string
        }
        Returns: string
      }
      credit_band_cap: {
        Args: { p_avail: number; p_floor: number; p_total: number }
        Returns: number
      }
      deleted_account_files: {
        Args: { p_limit?: number; p_user_id: string }
        Returns: {
          bucket_id: string
          name: string
        }[]
      }
      deleted_account_videos: {
        Args: { p_user_id: string }
        Returns: {
          file_id: string
          storage_key: string
        }[]
      }
      derive_market_id: { Args: { p_location: unknown }; Returns: string }
      derive_zone_from_location: {
        Args: { p_location: unknown }
        Returns: string
      }
      disable_all_email_notifications: {
        Args: { p_user_id: string }
        Returns: undefined
      }
      discovery_ceiling: {
        Args: { p_joins_60d: number; p_pushes_60d: number }
        Returns: number
      }
      dismiss_alert: {
        Args: { p_admin_id: string; p_alert_id: string }
        Returns: boolean
      }
      dispute_rebuttal_score: {
        Args: { p_match_result_id: string; p_player_id: string }
        Returns: boolean
      }
      evaluate_weekly_goals: {
        Args: never
        Returns: {
          hits: number
          misses: number
          players_evaluated: number
          rescued: number
          resets: number
          weeks_evaluated: number
        }[]
      }
      expire_old_reference_requests: { Args: never; Returns: number }
      expire_stale_match_invites: { Args: never; Returns: number }
      filter_games_by_block: {
        Args: { p_match_ids: string[] }
        Returns: string[]
      }
      find_direct_conversation: {
        Args: { p_player1: string; p_player2: string }
        Returns: string
      }
      generate_daily_analytics_snapshot: { Args: never; Returns: undefined }
      generate_recurring_matches: { Args: never; Returns: number }
      generate_unique_invite_code: { Args: never; Returns: string }
      generate_unique_referral_code: { Args: never; Returns: string }
      generate_weekly_matches_for_all_players: {
        Args: never
        Returns: {
          matches_created: number
          player_id: string
          player_name: string
        }[]
      }
      generate_weekly_matches_for_player: {
        Args: { p_player_id: string }
        Returns: {
          end_time: string
          facility_name: string
          match_date: string
          match_id: string
          sport_name: string
          start_time: string
        }[]
      }
      get_active_player_ban: {
        Args: { p_player_id: string }
        Returns: {
          ban_type: Database["public"]["Enums"]["ban_type_enum"]
          banned_at: string
          banned_by_admin_id: string
          expires_at: string
          id: string
          reason: string
        }[]
      }
      get_admin_alerts: {
        Args: { p_admin_id: string; p_include_read?: boolean; p_limit?: number }
        Returns: {
          action_url: string
          alert_type: string
          created_at: string
          id: string
          is_read: boolean
          message: string
          metadata: Json
          read_at: string
          severity: string
          source_id: string
          source_type: string
          title: string
        }[]
      }
      get_admin_audit_log: {
        Args: {
          p_action_type?: string
          p_admin_id?: string
          p_end_date?: string
          p_entity_type?: string
          p_limit?: number
          p_offset?: number
          p_severity?: string
          p_start_date?: string
        }
        Returns: {
          action_type: string
          admin_email: string
          admin_id: string
          admin_name: string
          admin_role: string
          created_at: string
          entity_id: string
          entity_name: string
          entity_type: string
          id: string
          metadata: Json
          new_data: Json
          old_data: Json
          severity: string
        }[]
      }
      get_admin_network_detail: {
        Args: { p_network_id: string }
        Returns: Json
      }
      get_admin_networks: {
        Args: {
          p_is_certified?: boolean
          p_is_private?: boolean
          p_limit?: number
          p_network_type?: string
          p_offset?: number
          p_search?: string
          p_sport_id?: string
        }
        Returns: {
          certified_at: string
          cover_image_url: string
          created_at: string
          created_by: string
          creator_name: string
          description: string
          id: string
          is_certified: boolean
          is_private: boolean
          max_members: number
          member_count: number
          name: string
          network_type: string
          network_type_display: string
          sport_id: string
          sport_name: string
          total_count: number
        }[]
      }
      get_admin_push_tokens: {
        Args: { p_alert_type: string; p_severity?: string }
        Returns: {
          admin_id: string
          platform: string
          push_token: string
        }[]
      }
      get_admin_setting: { Args: { p_key: string }; Returns: Json }
      get_alert_counts: {
        Args: { p_admin_id: string }
        Returns: {
          critical: number
          info: number
          total: number
          warning: number
        }[]
      }
      get_audit_log_stats: {
        Args: { p_days?: number }
        Returns: {
          actions_by_admin: Json
          actions_by_severity: Json
          actions_by_type: Json
          daily_counts: Json
          total_actions: number
        }[]
      }
      get_auto_invite_candidates: {
        Args: { p_match_id: string; p_max?: number }
        Returns: {
          player_id: string
        }[]
      }
      get_auto_invite_candidates_for_slot: {
        Args: {
          p_end_time: string
          p_expectation?: Database["public"]["Enums"]["match_type_enum"]
          p_facility_id: string
          p_gender?: Database["public"]["Enums"]["gender_enum"]
          p_host_id: string
          p_match_date: string
          p_max?: number
          p_sport_id: string
          p_start_time: string
        }
        Returns: {
          avatar_url: string
          first_name: string
          last_name: string
          player_id: string
          rating_label: string
          reputation_score: number
          reputation_tier: Database["public"]["Enums"]["reputation_tier"]
        }[]
      }
      get_auto_invite_funnel: {
        Args: {
          p_bucket?: string
          p_end_date: string
          p_is_auto?: boolean
          p_settle_hours?: number
          p_start_date: string
        }
        Returns: {
          accepted: number
          bucket_start: string
          decline_reasons: Json
          declined: number
          invites_in_flight: number
          invites_sent: number
          invites_settled: number
          matches_created: number
          median_response_hours: number
          no_response: number
          no_response_expired: number
          requests_approved: number
          requests_pending: number
          requests_refused: number
          requests_total: number
          responded: number
          sport_id: string
          sport_name: string
          time_suggested: number
        }[]
      }
      get_available_slots: {
        Args: { p_court_id: string; p_date: string }
        Returns: {
          end_time: string
          price_cents: number
          start_time: string
          template_source: string
        }[]
      }
      get_available_slots_batch: {
        Args: { p_court_ids: string[]; p_date_from: string; p_date_to: string }
        Returns: {
          out_court_id: string
          out_end_time: string
          out_price_cents: number
          out_slot_date: string
          out_start_time: string
          out_template_source: string
        }[]
      }
      get_ban_statistics: {
        Args: never
        Returns: {
          bans_this_month: number
          permanent_bans: number
          recidivism_rate: number
          temporary_bans: number
          total_active_bans: number
        }[]
      }
      get_broadcast_recipients: {
        Args: {
          p_active_since?: string
          p_city?: string
          p_country?: string
          p_genders?: string[]
          p_inactive_before?: string
          p_joined_before?: string
          p_joined_since?: string
          p_locales?: string[]
          p_max_age?: number
          p_min_age?: number
          p_onboarding?: string
          p_province?: string
          p_sport_ids?: string[]
          p_subscription?: string
        }
        Returns: {
          email: string
          first_name: string
          preferred_locale: string
          user_id: string
        }[]
      }
      get_certification_funnel: {
        Args: never
        Returns: {
          completion_rate: number
          step_name: string
          users_count: number
        }[]
      }
      get_check_in_context: {
        Args: { p_sport_id?: string; p_timezone?: string }
        Returns: {
          availability_covered_through: string
          availability_refresh_needed: boolean
          checkin_window: Json
          current_streak: number
          freeze_cap: number
          freeze_inventory: number
          frequency_already_set_this_week: boolean
          history_weeks: Json
          is_pending_check_in: boolean
          last_frequency_goal: number
          last_week_frequency_goal: number
          last_week_sessions_played: number
          longest_streak: number
          timezone: string
        }[]
      }
      get_checkin_match_opportunities: {
        Args: {
          p_limit?: number
          p_slots: Json
          p_sport_id?: string
          p_timezone?: string
        }
        Returns: {
          distance_meters: number
          match_id: string
        }[]
      }
      get_checkin_match_plan: {
        Args: {
          p_frequency_goal?: number
          p_max_invitees?: number
          p_slots: Json
          p_sport_id?: string
          p_timezone?: string
        }
        Returns: Json
      }
      get_compat_supply_snapshot: {
        Args: never
        Returns: {
          compatible_mean: number
          compatible_median: number
          density_mean: number
          density_median: number
          density_p25: number
          density_p75: number
          goal_bucket: string
          pct_played_any: number
          pct_played_compatible: number
          pct_zero_density: number
          played_compatible_mean: number
          played_mean: number
          players: number
          realization_pct: number
        }[]
      }
      get_compatible_players: {
        Args: {
          p_max_results?: number
          p_player_id: string
          p_rating_tolerance?: number
          p_sport_id: string
        }
        Returns: {
          display_name: string
          facility_id: string
          facility_name: string
          player_id: string
          rating_difference: number
          rating_value: number
        }[]
      }
      get_conversation_health: {
        Args: never
        Returns: {
          active_conversations: number
          avg_messages_per_conversation: number
          avg_response_time_minutes: number
          total_conversations: number
        }[]
      }
      get_discovery_fatigue: {
        Args: { p_as_of?: string }
        Returns: {
          app_push_off: number
          dose_bucket: string
          muted_pct: number
          muted_push: number
          players: number
        }[]
      }
      get_effective_templates: {
        Args: { p_court_id: string; p_date: string }
        Returns: {
          end_time: string
          price_cents: number
          slot_duration_minutes: number
          start_time: string
          template_source: string
        }[]
      }
      get_engagement_distribution: {
        Args: never
        Returns: {
          engagement_level: string
          percentage: number
          user_count: number
        }[]
      }
      get_feature_adoption: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          adoption_rate: number
          feature_name: string
          users_count: number
        }[]
      }
      get_feedback_module_display_name: {
        Args: { module_key: string }
        Returns: string
      }
      get_feedback_sentiment: {
        Args: never
        Returns: {
          bug_reports: number
          category: string
          feature_requests: number
          in_progress_count: number
          open_count: number
          resolved_count: number
        }[]
      }
      get_group_activity: {
        Args: { p_limit?: number; p_network_id: string }
        Returns: {
          activity_type: string
          created_at: string
          id: string
          metadata: Json
          network_id: string
          player_avatar_url: string
          player_first_name: string
          player_id: string
          player_last_name: string
          related_entity_id: string
        }[]
      }
      get_instructor_private_details: {
        Args: { p_instructor_ids: string[] }
        Returns: {
          email: string
          hourly_rate_cents: number
          id: string
          phone: string
        }[]
      }
      get_invitation_clicks_timeseries: {
        Args: { p_days?: number }
        Returns: {
          bucket_date: string
          clicks: number
          invitation_type: string
        }[]
      }
      get_invitation_stats: {
        Args: { p_days?: number }
        Returns: {
          attributed_signups: number
          clicks: number
          invitation_type: string
          unique_devices: number
        }[]
      }
      get_invitation_top_targets: {
        Args: { p_days?: number; p_invitation_type: string; p_limit?: number }
        Returns: {
          clicks: number
          target_id: string
          unique_devices: number
        }[]
      }
      get_just_for_you: {
        Args: {
          p_caller_id: string
          p_include_suggestions?: boolean
          p_latitude: number
          p_limit?: number
          p_longitude: number
          p_max_distance_km: number
          p_sport_id: string
          p_user_gender?: string
        }
        Returns: {
          facility_affinity: number
          kind: string
          match_payload: Json
          player_compatibility: number
          score: number
          score_history: number
          suggestion_payload: Json
        }[]
      }
      get_latest_metric: {
        Args: {
          p_metric_name: string
          p_metric_type: string
          p_sport_id?: string
        }
        Returns: number
      }
      get_match_analytics: {
        Args: { p_end_date: string; p_sport_id?: string; p_start_date: string }
        Returns: {
          avg_participants: number
          cancellation_rate: number
          completion_rate: number
          date: string
          matches_completed: number
          matches_created: number
        }[]
      }
      get_match_chat_adoption: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          avg_messages_per_match: number
          chat_adoption_rate: number
          matches_with_chat: number
          total_matches: number
        }[]
      }
      get_match_duration_types: {
        Args: never
        Returns: {
          label: string
          value: string
        }[]
      }
      get_match_fill_analytics: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          date: string
          matches_created: number
          matches_filled: number
          sport_id: string
          sport_name: string
        }[]
      }
      get_match_invite_candidates: {
        Args: {
          p_limit?: number
          p_match_id: string
          p_offset?: number
          p_reasons?: string[]
        }
        Returns: {
          active_recently: boolean
          available_at_slot: boolean
          badge_status: string
          city: string
          compat_score: number
          display_name: string
          distance_meters: number
          favorite_facility: boolean
          first_name: string
          gender: string
          id: string
          last_name: string
          played_together: boolean
          profile_picture_url: string
          rating_label: string
          rating_value: number
          reputation_is_public: boolean
          reputation_score: number
          reputation_tier: string
          responds_fast: boolean
          same_rating: boolean
          total_count: number
        }[]
      }
      get_match_quality_analytics: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          date: string
          feedback_checked_in: number
          feedback_done: number
          feedback_expected: number
          feedback_present: number
          feedback_rated: number
          is_auto_generated: boolean
          matches_all_checked_in: number
          matches_all_feedback: number
          matches_cancelled: number
          matches_created: number
          matches_fell_through: number
          matches_filled: number
          matches_mutual_cancel: number
          matches_pending: number
          matches_played: number
          matches_quality: number
          played_incomplete: number
          played_late: number
          played_low_rating: number
          played_no_show: number
          played_reported: number
          rating_count: number
          rating_sum: number
          sport_id: string
          sport_name: string
        }[]
      }
      get_match_statistics: {
        Args: { p_days?: number; p_sport_id?: string }
        Returns: {
          avg_participants: number
          cancelled_matches: number
          completed_matches: number
          scheduled_matches: number
          total_matches: number
        }[]
      }
      get_match_suggestions_anon: {
        Args: {
          p_lat: number
          p_limit?: number
          p_lng: number
          p_max_distance_km?: number
          p_sport_id: string
        }
        Returns: {
          facility_address: string
          facility_affinity: number
          facility_booking_url_tpl: string
          facility_city: string
          facility_data_provider_id: string
          facility_external_id: string
          facility_id: string
          facility_name: string
          facility_provider_type: string
          facility_timezone: string
          match_duration: Database["public"]["Enums"]["match_duration_enum"]
          match_type: Database["public"]["Enums"]["match_type_enum"]
          matchup_score: number
          opponent_avatar: string
          opponent_badge_status: Database["public"]["Enums"]["badge_status_enum"]
          opponent_first_name: string
          opponent_id: string
          opponent_last_name: string
          opponent_rating_label: string
          opponent_rating_value: number
          opponent_reputation_score: number
          opponent_reputation_tier: Database["public"]["Enums"]["reputation_tier"]
          overlapping_days_periods: Json
          player_compatibility: number
        }[]
      }
      get_match_suggestions_scored: {
        Args: {
          p_lat?: number
          p_limit?: number
          p_lng?: number
          p_player_id: string
          p_sport_id: string
        }
        Returns: {
          facility_address: string
          facility_affinity: number
          facility_booking_url_tpl: string
          facility_city: string
          facility_data_provider_id: string
          facility_external_id: string
          facility_id: string
          facility_name: string
          facility_provider_type: string
          facility_timezone: string
          match_duration: Database["public"]["Enums"]["match_duration_enum"]
          match_type: Database["public"]["Enums"]["match_type_enum"]
          matchup_score: number
          opponent_avatar: string
          opponent_badge_status: Database["public"]["Enums"]["badge_status_enum"]
          opponent_first_name: string
          opponent_id: string
          opponent_last_name: string
          opponent_rating_label: string
          opponent_rating_value: number
          opponent_reputation_score: number
          opponent_reputation_tier: Database["public"]["Enums"]["reputation_tier"]
          overlapping_days_periods: Json
          player_compatibility: number
          score_history: number
        }[]
      }
      get_match_type_types: {
        Args: never
        Returns: {
          label: string
          value: string
        }[]
      }
      get_matches_ready_for_closure: {
        Args: { batch_limit?: number; cutoff_hours?: number }
        Returns: {
          format: Database["public"]["Enums"]["match_format_enum"]
          id: string
        }[]
      }
      get_message_volume: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          date: string
          direct_messages: number
          group_messages: number
          match_messages: number
          total_messages: number
        }[]
      }
      get_metric_trend: {
        Args: {
          p_days?: number
          p_metric_name: string
          p_metric_type: string
          p_sport_id?: string
        }
        Returns: {
          metric_value: number
          snapshot_date: string
        }[]
      }
      get_morning_digest_eligible_users: {
        Args: { p_local_hour?: number }
        Returns: {
          email: string
          first_name: string
          lat: number
          lng: number
          max_travel_distance_km: number
          preferred_locale: string
          sport_id: string
          sport_name: string
          timezone: string
          user_id: string
        }[]
      }
      get_morning_digest_suggestions: {
        Args: { p_limit?: number; p_player_id: string; p_sport_id: string }
        Returns: {
          end_time: string
          facility_city: string
          facility_id: string
          facility_name: string
          match_date: string
          matchup_score: number
          opponent_badge_status: Database["public"]["Enums"]["badge_status_enum"]
          opponent_first_name: string
          opponent_id: string
          opponent_last_name: string
          opponent_rating_label: string
          opponent_reputation_tier: Database["public"]["Enums"]["reputation_tier"]
          start_time: string
        }[]
      }
      get_my_contest_rank: {
        Args: { p_contest_id: string; p_player_id: string }
        Returns: Json
      }
      get_my_player: {
        Args: never
        Returns: {
          address: string | null
          certified_organizer_at: string | null
          certified_organizer_by: string | null
          certified_organizer_notes: string | null
          chat_rules_agreed_at: string | null
          city: string | null
          country: string | null
          created_at: string | null
          expo_push_token: string | null
          gender: Database["public"]["Enums"]["gender_enum"] | null
          id: string
          is_certified_organizer: boolean
          last_seen_at: string | null
          latitude: number | null
          location: unknown
          longitude: number | null
          market_id: string | null
          max_travel_distance: number | null
          notification_match_requests: boolean | null
          notification_messages: boolean | null
          notification_reminders: boolean | null
          notifications_seen_at: string
          playing_hand: Database["public"]["Enums"]["playing_hand"] | null
          postal_code: string | null
          privacy_show_age: boolean | null
          privacy_show_availability: boolean | null
          privacy_show_location: boolean | null
          privacy_show_stats: boolean | null
          province: string | null
          push_notifications_enabled: boolean | null
          reputation_score: number
          timezone: string | null
          updated_at: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "player"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      get_my_points_to_defend: {
        Args: { p_within_days?: number }
        Returns: {
          board: string
          counts_now: boolean
          days_remaining: number
          earned_at: string
          expires_at: string
          ledger_id: string
          placement: string
          points: number
          sport_id: string
          tournament_id: string
          tournament_name: string
        }[]
      }
      get_my_profile: {
        Args: never
        Returns: {
          account_status: Database["public"]["Enums"]["account_status"] | null
          acquisition_channel: string | null
          bio: string | null
          birth_date: string | null
          created_at: string | null
          display_name: string | null
          email: string
          email_status: string
          email_verified: boolean | null
          first_name: string | null
          id: string
          is_active: boolean | null
          is_demo: boolean
          is_house_organizer: boolean
          last_active_at: string | null
          last_availability_refresh_sent_at: string | null
          last_morning_digest_sent_at: string | null
          last_name: string | null
          onboarding_completed: boolean | null
          phone: string | null
          phone_verified: boolean | null
          preferred_locale: Database["public"]["Enums"]["locale_enum"] | null
          profile_picture_url: string | null
          referral_code: string | null
          referral_invitation_type: string | null
          referral_target_id: string | null
          referred_by: string | null
          updated_at: string | null
          utm_campaign: string | null
          utm_content: string | null
          utm_medium: string | null
          utm_source: string | null
          utm_term: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "profile"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      get_my_sport_rank: {
        Args: { p_month?: string; p_sport_id: string }
        Returns: {
          games: number
          rank: number
        }[]
      }
      get_my_suspension: { Args: never; Returns: Json }
      get_my_tournament_ranking: {
        Args: { p_board?: string; p_season_code?: string }
        Returns: {
          events_played: number
          level_bucket: string
          points: number
          rank: number
          sport_id: string
        }[]
      }
      get_nearby_public_matches: {
        Args: {
          p_latitude: number
          p_limit?: number
          p_longitude: number
          p_max_distance_km: number
          p_sport_id: string
          p_user_gender?: string
        }
        Returns: {
          match_payload: Json
          score: number
        }[]
      }
      get_network_growth: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          cumulative_networks: number
          date: string
          members_joined: number
          networks_created: number
        }[]
      }
      get_network_match_integration: {
        Args: never
        Returns: {
          avg_matches_per_network: number
          networks_with_matches: number
          total_networks: number
          total_shared_matches: number
        }[]
      }
      get_network_pulse: {
        Args: { p_days_back?: number; p_network_id: string }
        Returns: Json
      }
      get_network_size_distribution: {
        Args: never
        Returns: {
          network_count: number
          percentage: number
          size_category: string
        }[]
      }
      get_onboarding_funnel:
        | {
            Args: { p_days?: number }
            Returns: {
              avg_time_seconds: number
              completion_rate: number
              completions: number
              screen_name: string
              total_views: number
            }[]
          }
        | {
            Args: { p_end_date: string; p_start_date: string }
            Returns: {
              avg_time_seconds: number
              completion_rate: number
              step_name: string
              users_count: number
            }[]
          }
      get_onboarding_gaps: { Args: { p_player_id?: string }; Returns: string[] }
      get_opponents_for_notification: {
        Args: { p_match_id: string; p_player_id: string }
        Returns: {
          display_name: string
          first_name: string
          player_id: string
        }[]
      }
      get_or_create_group_invite_code: {
        Args: { group_id: string }
        Returns: string
      }
      get_or_create_player_referral_code: {
        Args: { p_player_id: string }
        Returns: string
      }
      get_or_create_session_pairing_chat: {
        Args: { p_session_match_id: string }
        Returns: string
      }
      get_or_create_tournament_round_chat: {
        Args: { p_tournament_match_id: string }
        Returns: string
      }
      get_org_contacts: {
        Args: { p_organization_id: string; p_player_ids: string[] }
        Returns: {
          email: string
          id: string
          phone: string
        }[]
      }
      get_participants_for_check_in_reminder: {
        Args: { p_window_end: string; p_window_start: string }
        Returns: {
          format: string
          location_name: string
          match_date: string
          match_id: string
          participant_id: string
          player_id: string
          sport_name: string
          start_time: string
          timezone: string
        }[]
      }
      get_participants_for_feedback_reminder: {
        Args: { p_cutoff_end: string; p_cutoff_start: string }
        Returns: {
          end_time: string
          format: string
          match_date: string
          match_id: string
          needs_feedback: boolean
          needs_score: boolean
          participant_id: string
          player_expectation: string
          player_id: string
          sport_name: string
          start_time: string
          timezone: string
        }[]
      }
      get_participants_for_initial_feedback_notification: {
        Args: { p_cutoff_end: string; p_cutoff_start: string }
        Returns: {
          end_time: string
          format: string
          match_date: string
          match_id: string
          needs_feedback: boolean
          needs_score: boolean
          participant_id: string
          player_expectation: string
          player_id: string
          sport_name: string
          start_time: string
          timezone: string
        }[]
      }
      get_participants_for_match_starting_soon: {
        Args: { p_window_end: string; p_window_start: string }
        Returns: {
          format: string
          location_name: string
          match_date: string
          match_id: string
          participant_id: string
          player_id: string
          sport_name: string
          start_time: string
          timezone: string
        }[]
      }
      get_peer_rating_activity: {
        Args: never
        Returns: {
          avg_rating_difference: number
          completed_requests: number
          completion_rate: number
          total_requests: number
        }[]
      }
      get_pending_community_members: {
        Args: {
          p_community_id: string
          p_moderator_id?: string
          p_sport_id?: string
        }
        Returns: {
          added_by: string
          badge_status: string
          created_at: string
          id: string
          player_first_name: string
          player_id: string
          player_last_name: string
          player_name: string
          player_profile_picture: string
          rating_label: string
          rating_value: number
          referrer_name: string
          reputation_score: number
          reputation_tier: string
          reputation_total_events: number
          request_type: Database["public"]["Enums"]["network_member_request_type"]
        }[]
      }
      get_pending_policy_consents: {
        Args: never
        Returns: {
          current_version: number
          policy_type: string
        }[]
      }
      get_pending_reports_count: {
        Args: never
        Returns: {
          high_priority: number
          pending: number
          total: number
          under_review: number
        }[]
      }
      get_pending_score_confirmations: {
        Args: { p_player_id: string }
        Returns: {
          confirmation_deadline: string
          match_date: string
          match_id: string
          match_result_id: string
          network_id: string
          network_name: string
          opponent_avatar: string
          opponent_name: string
          player_team: number
          sport_icon_url: string
          sport_name: string
          submitted_by_avatar: string
          submitted_by_id: string
          submitted_by_name: string
          team1_score: number
          team2_score: number
          winning_team: number
        }[]
      }
      get_player_communities: {
        Args: { p_player_id: string; p_sport_id?: string }
        Returns: {
          cover_image_url: string
          created_at: string
          created_by: string
          description: string
          id: string
          is_certified: boolean
          is_private: boolean
          member_count: number
          membership_role: string
          membership_status: string
          min_rating_label: string
          min_rating_score_id: string
          min_rating_value: number
          name: string
          require_certified_rating: boolean
          sport_id: string
        }[]
      }
      get_player_conversations_filtered: {
        Args: {
          p_filter?: string
          p_limit?: number
          p_offset?: number
          p_player_id: string
          p_search?: string
          p_sport_id?: string
        }
        Returns: {
          conversation_type: string
          created_at: string
          id: string
          is_archived: boolean
          is_muted: boolean
          is_pinned: boolean
          last_message_at: string
          last_message_content: string
          last_message_id: string
          last_message_meta: Json
          last_message_sender_first_name: string
          last_message_sender_id: string
          last_message_type: string
          last_read_at: string
          match_date: string
          match_format: string
          match_id: string
          match_sport_name: string
          match_start_time: string
          network_cover_image_url: string
          network_id: string
          network_type: string
          other_participant_first_name: string
          other_participant_id: string
          other_participant_last_name: string
          other_participant_last_seen_at: string
          other_participant_picture_url: string
          participant_count: number
          picture_url: string
          title: string
          tournament_id: string
          tournament_name: string
          tournament_pool_number: number
          tournament_sport_name: string
          tournament_status: string
          unread_count: number
          updated_at: string
        }[]
      }
      get_player_conversations_optimized: {
        Args: { p_player_id: string; p_sport_id?: string }
        Returns: {
          conversation_type: string
          created_at: string
          id: string
          is_archived: boolean
          is_muted: boolean
          is_pinned: boolean
          last_message_at: string
          last_message_content: string
          last_message_id: string
          last_message_meta: Json
          last_message_sender_first_name: string
          last_message_sender_id: string
          last_message_type: string
          last_read_at: string
          match_date: string
          match_format: string
          match_id: string
          match_sport_name: string
          match_start_time: string
          network_cover_image_url: string
          network_id: string
          network_type: string
          other_participant_first_name: string
          other_participant_id: string
          other_participant_last_name: string
          other_participant_last_seen_at: string
          other_participant_picture_url: string
          participant_count: number
          picture_url: string
          title: string
          tournament_id: string
          tournament_name: string
          tournament_pool_number: number
          tournament_sport_name: string
          tournament_status: string
          unread_count: number
          updated_at: string
        }[]
      }
      get_player_distance: {
        Args: { p_latitude: number; p_longitude: number; p_player_id: string }
        Returns: number
      }
      get_player_groups: {
        Args: { p_player_id: string; p_sport_id?: string }
        Returns: {
          conversation_id: string
          cover_image_url: string
          created_at: string
          created_by: string
          description: string
          id: string
          is_private: boolean
          max_members: number
          member_count: number
          name: string
          sport_id: string
          updated_at: string
        }[]
      }
      get_player_match_history: {
        Args: {
          p_limit?: number
          p_offset?: number
          p_player_id: string
          p_sport_id?: string
        }
        Returns: {
          created_by: string
          format: string
          is_verified: boolean
          location_name: string
          match_date: string
          match_id: string
          participants: Json
          player_expectation: string
          result_id: string
          sets: Json
          sport_icon_url: string
          sport_id: string
          sport_name: string
          start_time: string
          target_team_number: number
          team1_score: number
          team2_score: number
          winning_team: number
        }[]
      }
      get_player_matches: {
        Args: {
          p_limit?: number
          p_offset?: number
          p_player_id: string
          p_sport_id?: string
          p_status_filter?: string
          p_time_filter?: string
        }
        Returns: {
          match_id: string
        }[]
      }
      get_player_online_status: {
        Args: { player_uuid: string }
        Returns: {
          is_online: boolean
          last_seen: string
        }[]
      }
      get_player_played_games: {
        Args: { p_player_id: string }
        Returns: {
          created_by: string
          custom_duration_minutes: number
          duration: Database["public"]["Enums"]["match_duration_enum"]
          match_date: string
        }[]
      }
      get_player_referral_stats: {
        Args: { p_player_id: string }
        Returns: Json
      }
      get_player_reports: {
        Args: {
          p_limit?: number
          p_offset?: number
          p_priority?: string
          p_report_type?: Database["public"]["Enums"]["report_type_enum"]
          p_reported_player_id?: string
          p_status?: Database["public"]["Enums"]["report_status_enum"]
        }
        Returns: {
          action_taken: string
          admin_notes: string
          created_at: string
          description: string
          evidence_urls: string[]
          id: string
          priority: string
          related_match_id: string
          report_type: Database["public"]["Enums"]["report_type_enum"]
          reported_player_avatar: string
          reported_player_id: string
          reported_player_name: string
          reporter_avatar: string
          reporter_id: string
          reporter_name: string
          resulting_ban_id: string
          reviewed_at: string
          reviewed_by: string
          reviewer_name: string
          status: Database["public"]["Enums"]["report_status_enum"]
          updated_at: string
        }[]
      }
      get_player_reputation_breakdown: {
        Args: { p_player_id: string }
        Returns: {
          games_completed: number
          late: number
          late_cancellations: number
          left_late: number
          no_shows: number
          on_time: number
          reviews_1: number
          reviews_2: number
          reviews_3: number
          reviews_4: number
          reviews_5: number
        }[]
      }
      get_players_by_play_attributes: {
        Args: {
          p_play_attributes: Database["public"]["Enums"]["play_attribute_enum"][]
          p_sport_id: string
        }
        Returns: {
          matching_attributes: number
          play_attributes: Database["public"]["Enums"]["play_attribute_enum"][]
          play_style: Database["public"]["Enums"]["play_style_enum"]
          player_id: string
        }[]
      }
      get_players_by_play_style: {
        Args: {
          p_play_style: Database["public"]["Enums"]["play_style_enum"]
          p_sport_id: string
        }
        Returns: {
          play_attributes: Database["public"]["Enums"]["play_attribute_enum"][]
          play_style: Database["public"]["Enums"]["play_style_enum"]
          player_id: string
        }[]
      }
      get_playing_hand_types: {
        Args: never
        Returns: {
          label: string
          value: string
        }[]
      }
      get_proof_counts: {
        Args: { p_player_rating_score_id: string }
        Returns: {
          current_level_proofs_count: number
          total_proofs_count: number
          valid_proofs_for_certification: number
        }[]
      }
      get_proof_endorsement_counts: {
        Args: { p_proof_id: string }
        Returns: {
          approvals_count: number
          declines_count: number
          total_count: number
        }[]
      }
      get_public_communities: {
        Args: {
          p_limit?: number
          p_offset?: number
          p_player_id?: string
          p_sport_id?: string
        }
        Returns: {
          cover_image_url: string
          created_at: string
          created_by: string
          description: string
          id: string
          is_certified: boolean
          is_member: boolean
          is_private: boolean
          member_count: number
          membership_role: string
          membership_status: string
          min_rating_label: string
          min_rating_score_id: string
          min_rating_value: number
          name: string
          require_certified_rating: boolean
          sport_id: string
        }[]
      }
      get_rating_distribution: {
        Args: { p_sport_id?: string }
        Returns: {
          certified_count: number
          percentage: number
          player_count: number
          rating_label: string
        }[]
      }
      get_rating_score_referees: {
        Args: { p_player_rating_score_id: string }
        Returns: {
          display_name: string
          first_name: string
          last_name: string
          profile_picture_url: string
          referee_id: string
          referee_is_certified: boolean
          referee_rating_label: string
          referee_rating_value: number
          reference_rating_label: string
          reference_rating_value: number
          responded_at: string
        }[]
      }
      get_rating_scores_by_type: {
        Args: {
          p_rating_system_code: Database["public"]["Enums"]["rating_system_code_enum"]
          p_sport_name: string
        }
        Returns: {
          description: string
          display_label: string
          id: string
          score_value: number
          skill_level: Database["public"]["Enums"]["skill_level"]
        }[]
      }
      get_rating_systems_for_sport: {
        Args: { p_sport_name: string }
        Returns: {
          code: Database["public"]["Enums"]["rating_system_code_enum"]
          default_initial_value: number
          description: string
          id: string
          is_active: boolean
          max_value: number
          min_value: number
          name: string
          step: number
        }[]
      }
      get_realtime_user_count: {
        Args: never
        Returns: {
          active_month: number
          active_today: number
          active_week: number
          new_today: number
          new_week: number
          total_users: number
        }[]
      }
      get_referral_leaderboard: {
        Args: { p_contest_id: string; p_limit?: number }
        Returns: {
          avatar_url: string
          display_name: string
          rank: number
          referral_count: number
          referrer_id: string
        }[]
      }
      get_report_types: {
        Args: never
        Returns: {
          count: number
          percentage: number
          report_type: string
        }[]
      }
      get_report_volume: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          date: string
          reports_created: number
          reports_resolved: number
          resolution_rate: number
        }[]
      }
      get_reputation_distribution: {
        Args: never
        Returns: {
          avg_score: number
          percentage: number
          tier: string
          user_count: number
        }[]
      }
      get_reputation_events: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          date: string
          negative_events: number
          positive_events: number
          total_events: number
        }[]
      }
      get_reputation_summary: {
        Args: { target_player_id: string }
        Returns: {
          is_public: boolean
          matches_completed: number
          negative_events: number
          positive_events: number
          score: number
          tier: Database["public"]["Enums"]["reputation_tier"]
          total_events: number
        }[]
      }
      get_resolution_metrics: {
        Args: never
        Returns: {
          avg_resolution_hours: number
          escalation_rate: number
          pending_reports: number
          resolved_within_sla_rate: number
        }[]
      }
      get_retention_cohort: {
        Args: { p_cohort_weeks?: number }
        Returns: {
          cohort_week: string
          retained_users: number
          retention_rate: number
          week_number: number
        }[]
      }
      get_screen_analytics: {
        Args: { p_end_date: string; p_limit?: number; p_start_date: string }
        Returns: {
          avg_duration_seconds: number
          screen_name: string
          unique_users: number
          view_count: number
        }[]
      }
      get_session_metrics: {
        Args: { p_end_date: string; p_start_date: string }
        Returns: {
          avg_screens_per_session: number
          avg_session_duration: number
          date: string
          total_sessions: number
          unique_users: number
        }[]
      }
      get_sport_activity_comparison: {
        Args: { p_end_date?: string; p_start_date?: string }
        Returns: {
          matches_completed: number
          sport_id: string
          sport_name: string
          total_matches: number
          unique_players: number
        }[]
      }
      get_sport_distribution:
        | {
            Args: never
            Returns: {
              percentage: number
              player_count: number
              sport_id: string
              sport_name: string
            }[]
          }
        | {
            Args: { p_end_date?: string; p_start_date?: string }
            Returns: {
              percentage: number
              sport_id: string
              sport_name: string
              user_count: number
            }[]
          }
      get_sport_facility_data: {
        Args: { p_sport_id?: string }
        Returns: {
          avg_utilization: number
          cities_count: number
          court_count: number
          facility_count: number
          peak_hours: string
          sport_id: string
          sport_name: string
        }[]
      }
      get_sport_growth_trends: {
        Args: {
          p_end_date?: string
          p_sport_id?: string
          p_start_date?: string
        }
        Returns: {
          new_matches: number
          new_players: number
          sport_id: string
          sport_name: string
          trend_date: string
        }[]
      }
      get_sport_leaderboard: {
        Args: {
          p_limit?: number
          p_market_id?: string
          p_month?: string
          p_offset?: number
          p_sport_id: string
        }
        Returns: {
          avatar_url: string
          display_name: string
          games: number
          player_id: string
          rank: number
        }[]
      }
      get_sport_popularity: {
        Args: never
        Returns: {
          active_last_30_days: number
          growth_percent: number
          match_count: number
          percentage: number
          player_count: number
          sport_id: string
          sport_name: string
        }[]
      }
      get_time_slot_starts: {
        Args: { p_duration_minutes: number; p_period: string }
        Returns: string[]
      }
      get_top_network_activity: {
        Args: { p_limit?: number }
        Returns: {
          activity_count: number
          last_activity_at: string
          member_count: number
          network_id: string
          network_name: string
        }[]
      }
      get_total_unread_count: { Args: { p_player_id: string }; Returns: number }
      get_tournament_co_organizers: {
        Args: { p_tournament_id: string }
        Returns: {
          added_at: string
          added_by: string
          tournament_id: string
          user_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "tournament_co_organizers"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      get_tournament_leaderboard: {
        Args: {
          p_board?: string
          p_level_filter?: string
          p_limit?: number
          p_market_id?: string
          p_offset?: number
          p_rating_score_id?: string
          p_season_code?: string
          p_sport_id: string
        }
        Returns: {
          avatar_url: string
          events_played: number
          full_name: string
          points: number
          rank: number
          user_id: string
        }[]
      }
      get_unread_conversations_count: {
        Args: { p_player_id: string }
        Returns: number
      }
      get_unread_conversations_count_for_sport: {
        Args: { p_player_id: string; p_sport_id?: string }
        Returns: number
      }
      get_upcoming_games_from_co_players: {
        Args: { p_limit?: number; p_match_id: string }
        Returns: {
          court_status: Database["public"]["Enums"]["court_status_enum"]
          end_time: string
          facility_id: string
          format: Database["public"]["Enums"]["match_format_enum"]
          host_avatar_url: string
          host_id: string
          host_name: string
          is_recurring: boolean
          join_mode: Database["public"]["Enums"]["match_join_mode_enum"]
          location_label: string
          location_type: Database["public"]["Enums"]["location_type_enum"]
          match_date: string
          match_id: string
          sport_id: string
          sport_name: string
          spots_open: number
          start_time: string
          timezone: string
        }[]
      }
      get_upcoming_matches_scored: {
        Args: {
          p_caller_id: string
          p_latitude: number
          p_limit?: number
          p_longitude: number
          p_max_distance_km: number
          p_sport_id: string
          p_user_gender?: string
        }
        Returns: {
          distance_meters: number
          facility_affinity: number
          match_id: string
          player_compatibility: number
          score_history: number
        }[]
      }
      get_user_conversation_ids: {
        Args: { user_id: string }
        Returns: string[]
      }
      get_user_created_match_ids: {
        Args: { p_player_id: string }
        Returns: string[]
      }
      get_user_demographics: { Args: never; Returns: Json }
      get_user_growth_trend: {
        Args: { p_end_date: string; p_interval?: string; p_start_date: string }
        Returns: {
          cumulative_users: number
          growth_rate: number
          new_users: number
          period: string
        }[]
      }
      get_user_participating_match_ids: {
        Args: { p_player_id: string }
        Returns: string[]
      }
      get_utm_signup_stats: {
        Args: { p_days?: number }
        Returns: {
          match_creators: number
          match_players: number
          matches_created: number
          matches_played: number
          signups: number
          utm_campaign: string
          utm_medium: string
          utm_source: string
        }[]
      }
      get_utm_totals_with_comparison: {
        Args: { p_days?: number }
        Returns: {
          current_matches_created: number
          current_matches_played: number
          current_signups: number
          current_total_signups: number
          previous_matches_created: number
          previous_matches_played: number
          previous_signups: number
          previous_total_signups: number
        }[]
      }
      grant_referral_credit_if_eligible: {
        Args: { p_referrer: string }
        Returns: undefined
      }
      insert_notification:
        | {
            Args: {
              p_body?: string
              p_expires_at?: string
              p_organization_id?: string
              p_payload?: Json
              p_priority?: Database["public"]["Enums"]["notification_priority_enum"]
              p_scheduled_at?: string
              p_target_id?: string
              p_title?: string
              p_type: Database["public"]["Enums"]["notification_type_enum"]
              p_user_id: string
            }
            Returns: {
              body: string | null
              created_at: string
              expires_at: string | null
              id: string
              organization_id: string | null
              payload: Json | null
              priority:
                | Database["public"]["Enums"]["notification_priority_enum"]
                | null
              read_at: string | null
              scheduled_at: string | null
              target_id: string | null
              title: string
              type: Database["public"]["Enums"]["notification_type_enum"]
              updated_at: string
              user_id: string
            }
            SetofOptions: {
              from: "*"
              to: "notification"
              isOneToOne: true
              isSetofReturn: false
            }
          }
        | {
            Args: {
              p_body?: string
              p_expires_at?: string
              p_payload?: Json
              p_priority?: string
              p_scheduled_at?: string
              p_target_id?: string
              p_title?: string
              p_type: string
              p_user_id: string
            }
            Returns: {
              body: string | null
              created_at: string
              expires_at: string | null
              id: string
              organization_id: string | null
              payload: Json | null
              priority:
                | Database["public"]["Enums"]["notification_priority_enum"]
                | null
              read_at: string | null
              scheduled_at: string | null
              target_id: string | null
              title: string
              type: Database["public"]["Enums"]["notification_type_enum"]
              updated_at: string
              user_id: string
            }
            SetofOptions: {
              from: "*"
              to: "notification"
              isOneToOne: true
              isSetofReturn: false
            }
          }
      insert_notifications: {
        Args: { p_notifications: Json }
        Returns: {
          body: string | null
          created_at: string
          expires_at: string | null
          id: string
          organization_id: string | null
          payload: Json | null
          priority:
            | Database["public"]["Enums"]["notification_priority_enum"]
            | null
          read_at: string | null
          scheduled_at: string | null
          target_id: string | null
          title: string
          type: Database["public"]["Enums"]["notification_type_enum"]
          updated_at: string
          user_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "notification"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      invitation_sender_allowed: {
        Args: {
          p_inviter_id: string
          p_org_role: string
          p_organization_id: string
          p_role: Database["public"]["Enums"]["app_role_enum"]
        }
        Returns: boolean
      }
      is_account_suspended: { Args: never; Returns: boolean }
      is_active_league_member: {
        Args: { p_league_id: string }
        Returns: boolean
      }
      is_admin: { Args: { check_uid?: string }; Returns: boolean }
      is_announcement_conversation: {
        Args: { p_conversation_id: string }
        Returns: boolean
      }
      is_conversation_participant: {
        Args: { conversation_id_param: string; user_id_param: string }
        Returns: boolean
      }
      is_enrolled_season_member: {
        Args: { p_season_id: string }
        Returns: boolean
      }
      is_league_organizer: { Args: { p_league_id: string }; Returns: boolean }
      is_match_creator: {
        Args: { p_match_id: string; p_player_id: string }
        Returns: boolean
      }
      is_match_participant: {
        Args: { p_match_id: string; p_player_id: string }
        Returns: boolean
      }
      is_network_creator: {
        Args: { network_id_param: string; user_id_param: string }
        Returns: boolean
      }
      is_network_member: {
        Args: { network_id_param: string; user_id_param: string }
        Returns: boolean
      }
      is_network_moderator: {
        Args: { network_id_param: string; user_id_param: string }
        Returns: boolean
      }
      is_network_shared_match: {
        Args: { p_match_id: string; p_viewer: string }
        Returns: boolean
      }
      is_org_admin: {
        Args: { org_id_param: string; user_id_param: string }
        Returns: boolean
      }
      is_org_member: {
        Args: { org_id_param: string; user_id_param: string }
        Returns: boolean
      }
      is_org_staff: {
        Args: { org_id_param: string; user_id_param: string }
        Returns: boolean
      }
      is_player_banned: { Args: { p_player_id: string }; Returns: boolean }
      is_player_online: { Args: { player_uuid: string }; Returns: boolean }
      is_public_match: { Args: { p_match_id: string }; Returns: boolean }
      is_tournament_organizer: {
        Args: { p_tournament_id: string }
        Returns: boolean
      }
      is_tournament_registrant: {
        Args: { p_tournament_id: string }
        Returns: boolean
      }
      join_group_by_invite_code: {
        Args: { p_invite_code: string; p_player_id: string }
        Returns: Json
      }
      league_accept_invite: {
        Args: { p_league_id: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_approve_member: {
        Args: { p_member_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_close: {
        Args: { p_league_id: string; p_reason: string; p_version_was: number }
        Returns: {
          categories: string[]
          closed_at: string | null
          closed_reason: string | null
          created_at: string
          default_rules: Json
          description: string | null
          facility_id: string | null
          id: string
          join_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          level: string | null
          logo_url: string | null
          market_id: string | null
          max_rating: number | null
          member_capacity: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_id: string
          sport_id: string
          status: Database["public"]["Enums"]["league_status"]
          surfaces: string[]
          updated_at: string
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
          waitlist_enabled: boolean
        }
        SetofOptions: {
          from: "*"
          to: "leagues"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_create: {
        Args: {
          p_description?: string
          p_facility_id?: string
          p_join_mode?: Database["public"]["Enums"]["tournament_registration_mode"]
          p_logo_url?: string
          p_max_rating?: number
          p_min_rating?: number
          p_min_reputation?: number
          p_name: string
          p_network_id?: string
          p_rules_override?: Json
          p_sport_id: string
          p_venue_name?: string
          p_visibility?: Database["public"]["Enums"]["tournament_visibility"]
        }
        Returns: {
          categories: string[]
          closed_at: string | null
          closed_reason: string | null
          created_at: string
          default_rules: Json
          description: string | null
          facility_id: string | null
          id: string
          join_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          level: string | null
          logo_url: string | null
          market_id: string | null
          max_rating: number | null
          member_capacity: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_id: string
          sport_id: string
          status: Database["public"]["Enums"]["league_status"]
          surfaces: string[]
          updated_at: string
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
          waitlist_enabled: boolean
        }
        SetofOptions: {
          from: "*"
          to: "leagues"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_get_by_invite_token: { Args: { p_token: string }; Returns: Json }
      league_invite_get_or_create: {
        Args: { p_league_id: string }
        Returns: {
          created_at: string
          created_by: string
          expires_at: string | null
          id: string
          kind: string
          label: string | null
          league_id: string
          max_uses: number | null
          revoked_at: string | null
          token: string
          uses: number
        }
        SetofOptions: {
          from: "*"
          to: "league_invite_links"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_invite_members: {
        Args: { p_league_id: string; p_user_ids: string[] }
        Returns: number
      }
      league_invite_reset: {
        Args: { p_league_id: string }
        Returns: {
          created_at: string
          created_by: string
          expires_at: string | null
          id: string
          kind: string
          label: string | null
          league_id: string
          max_uses: number | null
          revoked_at: string | null
          token: string
          uses: number
        }
        SetofOptions: {
          from: "*"
          to: "league_invite_links"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_is_public: { Args: { p_league_id: string }; Returns: boolean }
      league_join: {
        Args: { p_league_id: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_join_via_invite: {
        Args: { p_token: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_leave: {
        Args: { p_league_id: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_pause: {
        Args: { p_league_id: string; p_version_was: number }
        Returns: {
          categories: string[]
          closed_at: string | null
          closed_reason: string | null
          created_at: string
          default_rules: Json
          description: string | null
          facility_id: string | null
          id: string
          join_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          level: string | null
          logo_url: string | null
          market_id: string | null
          max_rating: number | null
          member_capacity: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_id: string
          sport_id: string
          status: Database["public"]["Enums"]["league_status"]
          surfaces: string[]
          updated_at: string
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
          waitlist_enabled: boolean
        }
        SetofOptions: {
          from: "*"
          to: "leagues"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_reinstate_member: {
        Args: { p_member_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_remove_member: {
        Args: { p_member_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_resume: {
        Args: { p_league_id: string; p_version_was: number }
        Returns: {
          categories: string[]
          closed_at: string | null
          closed_reason: string | null
          created_at: string
          default_rules: Json
          description: string | null
          facility_id: string | null
          id: string
          join_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          level: string | null
          logo_url: string | null
          market_id: string | null
          max_rating: number | null
          member_capacity: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_id: string
          sport_id: string
          status: Database["public"]["Enums"]["league_status"]
          surfaces: string[]
          updated_at: string
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
          waitlist_enabled: boolean
        }
        SetofOptions: {
          from: "*"
          to: "leagues"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_revoke_invite: {
        Args: { p_member_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_suspend_member: {
        Args: {
          p_member_id: string
          p_reason?: string
          p_until?: string
          p_version_was: number
        }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          id: string
          invited_by: string | null
          joined_at: string
          league_id: string
          left_at: string | null
          role: Database["public"]["Enums"]["league_role"]
          status: Database["public"]["Enums"]["league_member_status"]
          suspended_at: string | null
          suspended_reason: string | null
          suspended_until: string | null
          updated_at: string
          user_id: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "league_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_update: {
        Args: { p_league_id: string; p_patch: Json; p_version_was: number }
        Returns: {
          categories: string[]
          closed_at: string | null
          closed_reason: string | null
          created_at: string
          default_rules: Json
          description: string | null
          facility_id: string | null
          id: string
          join_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          level: string | null
          logo_url: string | null
          market_id: string | null
          max_rating: number | null
          member_capacity: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_id: string
          sport_id: string
          status: Database["public"]["Enums"]["league_status"]
          surfaces: string[]
          updated_at: string
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
          waitlist_enabled: boolean
        }
        SetofOptions: {
          from: "*"
          to: "leagues"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      league_waitlist_position: {
        Args: { p_league_id: string }
        Returns: {
          queue_rank: number
          queue_size: number
        }[]
      }
      lift_expired_suspensions: { Args: never; Returns: number }
      list_utm_campaigns: {
        Args: { p_include_archived?: boolean }
        Returns: {
          archived_at: string
          created_at: string
          description: string
          display_name: string
          id: string
          is_active: boolean
          slug: string
        }[]
      }
      log_active_rating_change: {
        Args: { p_player_id: string; p_sport_id: string }
        Returns: undefined
      }
      log_admin_action: {
        Args: {
          p_action_type: Database["public"]["Enums"]["admin_action_type_enum"]
          p_admin_id: string
          p_entity_id?: string
          p_entity_name?: string
          p_entity_type: Database["public"]["Enums"]["admin_entity_type_enum"]
          p_metadata?: Json
          p_new_data?: Json
          p_old_data?: Json
          p_severity?: string
        }
        Returns: string
      }
      log_referral_click: {
        Args: {
          p_device_fingerprint: string
          p_invitation_type?: string
          p_ip_address?: string
          p_referral_code: string
          p_target_id?: string
          p_user_agent?: string
          p_utm?: Json
          p_web_distinct_id?: string
        }
        Returns: undefined
      }
      lt_advance_double_walkover: {
        Args: { p_tm_id: string }
        Returns: undefined
      }
      lt_advance_tournament_winner: {
        Args: {
          p_tournament_match_id: string
          p_winner_registration_id: string
        }
        Returns: undefined
      }
      lt_assert_league_rules: { Args: { p_rules: Json }; Returns: undefined }
      lt_assert_rating_band: {
        Args: {
          p_max: number
          p_min: number
          p_partner?: boolean
          p_sport_id: string
          p_user_id: string
        }
        Returns: undefined
      }
      lt_assert_rating_ceiling: {
        Args: {
          p_max: number
          p_partner?: boolean
          p_sport_id: string
          p_user_id: string
        }
        Returns: undefined
      }
      lt_booking_is_firm: {
        Args: { p_tournament_match_id: string }
        Returns: boolean
      }
      lt_cancel_refund_candidates: {
        Args: never
        Returns: {
          currency: string
          entry_cents: number
          payment_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          released_transfer_id: string
          stripe_charge_id: string
          stripe_payment_intent_id: string
        }[]
      }
      lt_cancel_refund_preview: {
        Args: { p_tournament_id: string }
        Returns: {
          card_cents: number
          credit_cents: number
          currency: string
          paid_count: number
        }[]
      }
      lt_cancel_undrawn_tournaments: { Args: never; Returns: number }
      lt_card_back_cents: {
        Args: {
          p: Database["public"]["Tables"]["lt_registration_payment"]["Row"]
        }
        Returns: number
      }
      lt_champion_base: { Args: never; Returns: number }
      lt_claim_payment: {
        Args: { p_action: string; p_payment_id: string }
        Returns: boolean
      }
      lt_close_due_session_confirmations: { Args: never; Returns: number }
      lt_close_due_tournament_registrations: { Args: never; Returns: number }
      lt_contest_window: { Args: { p_match_id: string }; Returns: string }
      lt_credit_back_cents: {
        Args: {
          p: Database["public"]["Tables"]["lt_registration_payment"]["Row"]
        }
        Returns: number
      }
      lt_draw_multiplier: { Args: { p_n: number }; Returns: number }
      lt_effective_match_deadline: {
        Args: {
          p_tm: Database["public"]["Tables"]["tournament_matches"]["Row"]
        }
        Returns: string
      }
      lt_enqueue_tournament_closing_soon: { Args: never; Returns: number }
      lt_ensure_pool_room: {
        Args: { p_pool_number: number; p_tournament_id: string }
        Returns: string
      }
      lt_ensure_ranking_season: { Args: { p_at: string }; Returns: string }
      lt_entry_charged_cents: {
        Args: {
          p_entry_cents: number
          p_entry_tax_cents: number
          p_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
        }
        Returns: number
      }
      lt_entry_paid_cents: {
        Args: {
          p: Database["public"]["Tables"]["lt_registration_payment"]["Row"]
        }
        Returns: number
      }
      lt_event_earnings: {
        Args: { p_season_id?: string; p_tournament_id?: string }
        Returns: {
          charged_cents: number
          currency: string
          dispute_lost_cents: number
          entry_cents: number
          fee_tax_cents: number
          held_cents: number
          net_to_organizer_cents: number
          paid_count: number
          pending_count: number
          refunded_cents: number
          refunded_count: number
          released_count: number
          service_fee_cents: number
        }[]
      }
      lt_expire_stale_registration_payments: { Args: never; Returns: number }
      lt_finalize_paid_registration: {
        Args: { p_payment_id: string }
        Returns: {
          already_seated: boolean
          ledger_promoted: boolean
          leg: string
          seated: boolean
        }[]
      }
      lt_forfeit_score: {
        Args: {
          p_format: Database["public"]["Enums"]["match_format"]
          p_games_per_set: number
          p_points_per_game: number
          p_winner_is_p1: boolean
        }
        Returns: string
      }
      lt_format_date_fr:
        | { Args: { p_ts: string }; Returns: string }
        | { Args: { p_ts: string; p_tz: string }; Returns: string }
      lt_funnel_accept_booking: {
        Args: { p_tournament_match_id: string }
        Returns: {
          accepted_at: string | null
          accepted_by: string | null
          booked_at: string
          booked_by: string
          match_id: string
          tentative_until: string
          tournament_match_id: string
        }
        SetofOptions: {
          from: "*"
          to: "lt_pairing_booking"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      lt_funnel_book_mutual_option: {
        Args: { p_message_id: string; p_option_index: number }
        Returns: string
      }
      lt_funnel_declare_forfeit: {
        Args: { p_tournament_match_id: string }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      lt_funnel_ping_opponent: {
        Args: { p_tournament_match_id: string }
        Returns: number
      }
      lt_funnel_repropose_slot: {
        Args: {
          p_facility_id?: string
          p_place_name?: string
          p_slot_start: string
          p_tournament_match_id: string
        }
        Returns: string
      }
      lt_get_or_create_session_pairing_chat_unchecked: {
        Args: { p_session_match_id: string }
        Returns: string
      }
      lt_get_or_create_tournament_chat: {
        Args: { p_tournament_id: string }
        Returns: string
      }
      lt_get_or_create_tournament_round_chat_unchecked: {
        Args: { p_tournament_match_id: string }
        Returns: string
      }
      lt_hours_in_window: {
        Args: {
          p_from: string
          p_grid: Json
          p_timezone?: string
          p_to: string
        }
        Returns: number
      }
      lt_league_default_rules: { Args: { p_sport_id: string }; Returns: Json }
      lt_league_promote_waitlist_head: {
        Args: { p_league_id: string }
        Returns: boolean
      }
      lt_lift_expired_suspensions: { Args: never; Returns: number }
      lt_match_restore_state: {
        Args: { p_tournament_match_id: string }
        Returns: Json
      }
      lt_min_rating_level_multiplier: {
        Args: { p_min_rating: number; p_sport_id: string }
        Returns: number
      }
      lt_money_watchlist: {
        Args: never
        Returns: {
          detail: string
          key: string
          kind: string
          remind: boolean
          title: string
        }[]
      }
      lt_notify_knockout_published: {
        Args: { p_tournament_id: string }
        Returns: undefined
      }
      lt_notify_pairing_deadline_regranted: {
        Args: { p_deadline_at: string; p_tournament_match_id: string }
        Returns: undefined
      }
      lt_notify_pool_forfeit: {
        Args: { p_match_ids: string[]; p_registration_id: string }
        Returns: undefined
      }
      lt_notify_pools_published: {
        Args: { p_tournament_id: string }
        Returns: undefined
      }
      lt_notify_tournament_cancelled: {
        Args: { p_rule?: string; p_tm_id: string }
        Returns: undefined
      }
      lt_notify_tournament_deadline_changed: {
        Args: {
          p_bracket_side: string
          p_rounds: number[]
          p_tournament_id: string
        }
        Returns: undefined
      }
      lt_notify_tournament_escalated: {
        Args: { p_reason?: string; p_tm_id: string }
        Returns: undefined
      }
      lt_notify_tournament_match_ready: {
        Args: { p_tm_id: string }
        Returns: undefined
      }
      lt_notify_tournament_walkover: {
        Args: {
          p_double: boolean
          p_rule?: string
          p_tm_id: string
          p_winner: string
        }
        Returns: undefined
      }
      lt_nudge_tournament_gates: { Args: never; Returns: number }
      lt_order_avoid_repeat: {
        Args: { p_pool: string[]; p_season_id: string }
        Returns: string[]
      }
      lt_pairing_gate_ready: { Args: { p_tm_id: string }; Returns: boolean }
      lt_pairing_score_context: {
        Args: { p_session_match_id?: string; p_tournament_match_id?: string }
        Returns: Json
      }
      lt_parse_score: {
        Args: { p_score: string }
        Returns: Record<string, unknown>
      }
      lt_payment_alert_raise: {
        Args: {
          p_detail: string
          p_key: string
          p_kind: string
          p_remind?: boolean
          p_title: string
        }
        Returns: undefined
      }
      lt_payment_alerts_claim: {
        Args: never
        Returns: {
          detail: string
          first_seen_at: string
          is_reminder: boolean
          key: string
          kind: string
          title: string
        }[]
      }
      lt_payment_alerts_sent: { Args: { p_keys: string[] }; Returns: undefined }
      lt_payments_by_intent: {
        Args: { p_intents: string[] }
        Returns: {
          dispute_status: string
          id: string
          owed_back: boolean
          share_cents: number
          stripe_payment_intent_id: string
          stripe_payout_id: string
        }[]
      }
      lt_payout_accounts: {
        Args: never
        Returns: {
          stripe_account_id: string
        }[]
      }
      lt_phase_deadline: {
        Args: {
          p_bracket_side: string
          p_round_number: number
          p_tournament_id: string
        }
        Returns: string
      }
      lt_phase_grid_avail: {
        Args: { p_tournament_match_id: string }
        Returns: Json
      }
      lt_pool_room_composer_locked: {
        Args: { p_conversation_id: string }
        Returns: boolean
      }
      lt_post_system_match_organizer_card: {
        Args: { p_tournament_match_id: string }
        Returns: string
      }
      lt_prize_rating_ceiling_days: { Args: never; Returns: number }
      lt_propagate_match_result_to_bracket: {
        Args: { p_match_result_id: string }
        Returns: undefined
      }
      lt_propagate_match_result_to_session: {
        Args: { p_match_result_id: string }
        Returns: undefined
      }
      lt_ranking_window: { Args: never; Returns: string }
      lt_rating_skill_bucket: {
        Args: { p_skill_level: Database["public"]["Enums"]["skill_level"] }
        Returns: string
      }
      lt_record_outside_refund: {
        Args: { p_payment_id: string; p_refunded_cents: number }
        Returns: {
          already_paid_out: boolean
          event_name: string
          organizer_amount_cents: number
          status: string
          still_in: boolean
        }[]
      }
      lt_regenerate_system_organizer_card: {
        Args: { p_actor_id?: string; p_tournament_match_id: string }
        Returns: string
      }
      lt_registration_display_name: {
        Args: { p_registration_id: string }
        Returns: string
      }
      lt_registration_result: {
        Args: { p_registration_id: string }
        Returns: {
          avatar_url: string
          best_win_name: string
          best_win_seed: number
          display_name: string
          field_size: number
          forfeited: boolean
          losses: number
          partner_name: string
          placement: string
          points: number
          pool_letter: string
          pool_rank: number
          referral_code: string
          registration_id: string
          seed_rank: number
          stage: string
          tournament_id: string
          user_id: string
          wins: number
        }[]
      }
      lt_registration_users: { Args: { p_reg: string }; Returns: string[] }
      lt_release_candidates: {
        Args: never
        Returns: {
          currency: string
          due_at: string
          event_id: string
          event_name: string
          organizer_amount_cents: number
          organizer_id: string
          organizer_onboarded: boolean
          organizer_stripe_account_id: string
          payment_id: string
          refund_amount_cents: number
          stripe_charge_id: string
          stripe_payment_intent_id: string
        }[]
      }
      lt_release_unpaid_slot: {
        Args: { p_payment_id: string }
        Returns: boolean
      }
      lt_report_restricted_organizer: {
        Args: { p_organizer_id: string }
        Returns: boolean
      }
      lt_reputation_targets: {
        Args: { p_registration: string; p_tournament_match_id: string }
        Returns: string[]
      }
      lt_resolve_due_tournament_matches: {
        Args: { p_dry_run?: boolean }
        Returns: number
      }
      lt_restore_tournament_match: {
        Args: { p_automatic?: boolean; p_tournament_match_id: string }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      lt_restore_window_open: {
        Args: { p_tournament_match_id: string }
        Returns: boolean
      }
      lt_rotate_for_round: {
        Args: { p_ids: string[]; p_round: number }
        Returns: string[]
      }
      lt_run_session_sheet: {
        Args: { p_action: string; p_session_id: string; p_version_was: number }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      lt_score_for_side: {
        Args: { p_is_player1: boolean; p_score: string }
        Returns: string
      }
      lt_seed_positions: { Args: { p_size: number }; Returns: number[] }
      lt_send_session_confirm_reminders: { Args: never; Returns: number }
      lt_send_tournament_deadline_nudges: { Args: never; Returns: number }
      lt_session_default_timezone: {
        Args: { p_facility_id: string; p_season_id: string }
        Returns: string
      }
      lt_side_effort: {
        Args: { p_tm_id: string; p_users: string[] }
        Returns: Json
      }
      lt_side_signals: {
        Args: { p_registration_id: string; p_tournament_match_id: string }
        Returns: Json
      }
      lt_snap_ranking_multiplier: { Args: { p_mult: number }; Returns: number }
      lt_sport_rating_system: { Args: { p_sport_id: string }; Returns: string }
      lt_tournament_ranking_multiplier: {
        Args: { p_tournament_id: string }
        Returns: {
          draw_size: number
          multiplier: number
        }[]
      }
      lt_tournament_seed_order: {
        Args: { p_tournament_id: string }
        Returns: {
          circuit_points: number
          circuit_rank: number
          rating: number
          registration_id: string
          seed_rank: number
          suggested_seed: number
        }[]
      }
      lt_unpaid_share_cents: {
        Args: {
          p: Database["public"]["Tables"]["lt_registration_payment"]["Row"]
        }
        Returns: number
      }
      lt_user_acted: {
        Args: { p_tournament_match_id: string; p_user: string }
        Returns: boolean
      }
      lt_user_is_fr: { Args: { p_user_id: string }; Returns: boolean }
      lt_withdraw_refund_candidates: {
        Args: never
        Returns: {
          currency: string
          entry_cents: number
          full_refund: boolean
          payment_id: string
          stripe_charge_id: string
          stripe_payment_intent_id: string
        }[]
      }
      mark_alert_read: {
        Args: { p_admin_id: string; p_alert_id: string }
        Returns: boolean
      }
      mark_all_alerts_read: { Args: { p_admin_id: string }; Returns: number }
      mark_check_in_reminder_sent: {
        Args: { p_participant_ids: string[] }
        Returns: number
      }
      mark_feedback_reminders_sent: {
        Args: { p_participant_ids: string[] }
        Returns: number
      }
      mark_initial_feedback_notifications_sent: {
        Args: { p_participant_ids: string[] }
        Returns: number
      }
      mark_match_starting_soon_sent: {
        Args: { p_participant_ids: string[] }
        Returns: number
      }
      mark_message_as_delivered: {
        Args: { p_message_id: string }
        Returns: undefined
      }
      mark_messages_as_delivered: {
        Args: { p_conversation_id: string; p_recipient_id: string }
        Returns: undefined
      }
      mark_messages_as_read: {
        Args: { p_conversation_id: string; p_reader_id: string }
        Returns: undefined
      }
      mark_notifications_seen: { Args: never; Returns: undefined }
      match_contest_state: { Args: { p_match_id: string }; Returns: Json }
      match_organizer_add_custom_option: {
        Args: {
          p_facility_id?: string
          p_message_id: string
          p_place_name?: string
          p_slot_start: string
        }
        Returns: number
      }
      match_organizer_options: {
        Args: {
          p_avail_override?: Json
          p_limit?: number
          p_player_ids: string[]
          p_sport_id: string
          p_window_days?: number
        }
        Returns: {
          court_confirmed: boolean
          court_count: number
          court_name: string
          court_state: string
          day_label: string
          distance_km: number
          facility_id: string
          facility_name: string
          fav_count: number
          free_count: number
          hour_of_day: number
          option_key: string
          price_cents: number
          score: number
          slot_start: string
          tier: string
        }[]
      }
      milestone_1000_reached: { Args: never; Returns: boolean }
      min_favorite_facilities: { Args: never; Returns: number }
      momentum_bucket: {
        Args: { p_key: string; p_user: string }
        Returns: number
      }
      momentum_enabled_for: {
        Args: { p_key: string; p_user: string }
        Returns: boolean
      }
      notify_match_result_declared: {
        Args: { p_result_id: string }
        Returns: undefined
      }
      parse_match_duration_to_minutes: {
        Args: { p_duration: string }
        Returns: number
      }
      pending_account_cleanups: {
        Args: { p_limit?: number }
        Returns: string[]
      }
      plan_weekly_matches_for_player: {
        Args: {
          p_goal_override?: number
          p_player_id: string
          p_slots: Json
          p_sport_id?: string
        }
        Returns: {
          compatible_count: number
          court_status: string
          duration: Database["public"]["Enums"]["match_duration_enum"]
          end_time: string
          facility_address: string
          facility_id: string
          facility_name: string
          location_type: string
          match_date: string
          match_type: Database["public"]["Enums"]["match_type_enum"]
          min_rating_label: string
          min_rating_score_id: string
          sport_id: string
          sport_name: string
          start_time: string
        }[]
      }
      player_activity_score: { Args: { p_player_id: string }; Returns: number }
      player_credit_available_cents: {
        Args: { p_player: string }
        Returns: number
      }
      player_current_week_start: {
        Args: { p_player_id: string }
        Returns: string
      }
      player_history_score: {
        Args: { p_caller_id: string; p_opponent_id: string }
        Returns: number
      }
      player_rating_ceiling: {
        Args: { p_days: number; p_player_id: string; p_sport_id: string }
        Returns: number
      }
      player_responsiveness_score: {
        Args: { p_player_id: string; p_window_days?: number }
        Returns: number
      }
      player_timezone: { Args: { p_player_id: string }; Returns: string }
      players_needing_checkin_reminder: {
        Args: { p_dedupe_hours?: number; p_target_local_hour?: number }
        Returns: {
          player_id: string
          preferred_locale: string
        }[]
      }
      players_needing_streak_reset: {
        Args: never
        Returns: {
          current_streak: number
          freeze_inventory: number
          last_checkin_week_start: string
          player_id: string
          player_last_week: string
        }[]
      }
      post_global_announcement: {
        Args: {
          p_content: string
          p_language?: string
          p_market_id?: string
          p_sport_id?: string
        }
        Returns: string
      }
      process_announcement_fanout: {
        Args: { p_batch_size?: number }
        Returns: number
      }
      process_tournament_closing_soon_fanout: {
        Args: { p_batch_size?: number }
        Returns: number
      }
      process_tournament_registration_fanout: {
        Args: { p_batch_size?: number }
        Returns: number
      }
      propose_rebuttal_score: {
        Args: {
          p_match_result_id: string
          p_player_id: string
          p_sets: Json
          p_winning_team: number
        }
        Returns: boolean
      }
      recalc_season_ranking: {
        Args: { p_season_id: string }
        Returns: undefined
      }
      recalculate_player_reputation: {
        Args: {
          apply_decay?: boolean
          min_events_for_public?: number
          target_player_id: string
        }
        Returns: {
          calculated_at: string
          created_at: string
          is_public: boolean
          last_decay_calculation: string | null
          matches_completed: number
          negative_events: number
          player_id: string
          positive_events: number
          reputation_score: number
          reputation_tier: Database["public"]["Enums"]["reputation_tier"]
          total_events: number
          updated_at: string
        }
        SetofOptions: {
          from: "*"
          to: "player_reputation"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      record_account_cleanup: {
        Args: { p_error?: string; p_user_id: string }
        Returns: boolean
      }
      record_review_prompt_shown: {
        Args: { p_trigger: string }
        Returns: undefined
      }
      record_weekly_checkin: {
        Args: {
          p_auto_create: boolean
          p_auto_invite: boolean
          p_frequency_goal: number
          p_goal_is_explicit?: boolean
          p_match_plan?: Json
          p_sport_id?: string
          p_timezone?: string
        }
        Returns: {
          created_matches: Json
          freeze_earned: boolean
          freezes: number
          longest_streak: number
          milestone_reached: boolean
          new_streak: number
        }[]
      }
      recurring_watch_facility_ids: {
        Args: { p_limit?: number }
        Returns: string[]
      }
      reevaluate_certification_for_player_rating: {
        Args: { p_player_rating_score_id: string }
        Returns: undefined
      }
      refer_player_to_community: {
        Args: {
          p_community_id: string
          p_referred_player_id: string
          p_referrer_id?: string
        }
        Returns: string
      }
      refuse_suspended_accounts: { Args: never; Returns: undefined }
      register_admin_device: {
        Args: {
          p_admin_id: string
          p_device_name?: string
          p_platform: string
          p_push_token: string
        }
        Returns: string
      }
      reject_community_member: {
        Args: {
          p_community_id: string
          p_member_id: string
          p_rejector_id?: string
        }
        Returns: boolean
      }
      release_push_token: { Args: { p_push_token: string }; Returns: undefined }
      request_account_deletion: {
        Args: { p_token?: string; p_user_id: string }
        Returns: Json
      }
      request_facility_refresh: {
        Args: { p_facility_ids: string[] }
        Returns: number
      }
      request_to_join_community: {
        Args: { p_community_id: string; p_player_id?: string }
        Returns: string
      }
      reserve_player_credit: {
        Args: {
          p_cap: number
          p_floor: number
          p_payment_id: string
          p_player: string
        }
        Returns: number
      }
      reset_group_invite_code: {
        Args: { p_group_id: string; p_moderator_id: string }
        Returns: string
      }
      resolve_facility_providers: {
        Args: { p_facility_ids: string[] }
        Returns: {
          api_base_url: string
          api_config: Json
          booking_url_template: string
          external_provider_id: string
          facility_id: string
          facility_type_sport_map: Json
          provider_type: string
          served_sport_ids: string[]
          sports: Json
          timezone: string
        }[]
      }
      resolve_facility_report: {
        Args: {
          p_action: string
          p_admin_id: string
          p_notes?: string
          p_report_id: string
        }
        Returns: {
          admin_notes: string | null
          created_at: string
          description: string | null
          facility_id: string
          id: string
          priority: string | null
          reason: Database["public"]["Enums"]["facility_report_reason_enum"]
          reporter_id: string
          reviewed_at: string | null
          reviewed_by: string | null
          status: Database["public"]["Enums"]["report_status_enum"]
          suggested_value: Json | null
          updated_at: string
        }
        SetofOptions: {
          from: "*"
          to: "facility_report"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      resolve_invitation_targets: {
        Args: { p_invitation_type: string; p_target_ids: string[] }
        Returns: {
          display_name: string
          target_id: string
        }[]
      }
      resolve_service_fee_policy: {
        Args: {
          p_event_cap_cents?: number
          p_event_flat_cents?: number
          p_event_pct_bps?: number
          p_organizer_id: string
        }
        Returns: {
          cap_cents: number
          flat_cents: number
          pct_bps: number
        }[]
      }
      resolve_timezone: {
        Args: { p_market_id: string; p_timezone: string }
        Returns: string
      }
      review_player_report: {
        Args: {
          p_action_taken?: string
          p_admin_id: string
          p_admin_notes?: string
          p_ban_id?: string
          p_report_id: string
          p_status: Database["public"]["Enums"]["report_status_enum"]
        }
        Returns: boolean
      }
      review_prompt_eligibility: { Args: never; Returns: Json }
      schedule_morning_digest: {
        Args: { p_local_hour?: number; p_shard_count?: number }
        Returns: number
      }
      search_conversation_messages: {
        Args: { p_conversation_id: string; p_limit?: number; p_query: string }
        Returns: {
          content: string
          conversation_id: string
          created_at: string
          id: string
          rank: number
          sender_id: string
        }[]
      }
      search_facilities_nearby: {
        Args: {
          p_court_types?: string[]
          p_facility_types?: string[]
          p_favorites_only?: boolean
          p_has_availabilities?: boolean
          p_has_lighting?: boolean
          p_has_open_slots?: boolean
          p_latitude: number
          p_limit?: number
          p_longitude: number
          p_max_distance_km?: number
          p_max_hour?: number
          p_membership_required?: boolean
          p_min_hour?: number
          p_offset?: number
          p_organization_nature?: string
          p_player_id?: string
          p_search_query?: string
          p_slot_date?: string
          p_sport_ids: string[]
          p_surface_types?: string[]
          p_user_gender?: string
        }
        Returns: {
          address: string
          availability_slots: Json
          booking_url_template: string
          city: string
          court_count: number
          data_provider_id: string
          data_provider_type: string
          distance_meters: number
          external_provider_id: string
          facility_type: string
          id: string
          is_favorite: boolean
          is_first_come_first_serve: boolean
          latitude: number
          longitude: number
          membership_required: boolean
          name: string
          organization_nature: string
          sport_ids: string[]
          timezone: string
          upcoming_match_count: number
        }[]
      }
      search_facilities_nearby_count: {
        Args: {
          p_court_types?: string[]
          p_facility_types?: string[]
          p_has_availabilities?: boolean
          p_has_lighting?: boolean
          p_has_open_slots?: boolean
          p_latitude: number
          p_longitude: number
          p_max_distance_km?: number
          p_max_hour?: number
          p_membership_required?: boolean
          p_min_hour?: number
          p_search_query?: string
          p_slot_date?: string
          p_sport_ids: string[]
          p_surface_types?: string[]
        }
        Returns: number
      }
      search_matches_nearby: {
        Args: {
          p_latitude: number
          p_limit?: number
          p_longitude: number
          p_max_distance_km: number
          p_offset?: number
          p_sport_id: string
          p_user_gender?: string
        }
        Returns: {
          distance_meters: number
          match_id: string
        }[]
      }
      search_players_nearby: {
        Args: {
          p_availability?: string
          p_blocked_only?: boolean
          p_blocked_player_ids?: string[]
          p_certified_only?: boolean
          p_current_user_id?: string
          p_day?: string
          p_exclude_player_ids?: string[]
          p_favorite_player_ids?: string[]
          p_favorites_only?: boolean
          p_gender?: string
          p_latitude?: number
          p_limit?: number
          p_longitude?: number
          p_max_hour?: number
          p_min_hour?: number
          p_min_skill_value?: number
          p_min_travel_distance_km?: number
          p_offset?: number
          p_play_style?: string
          p_rating_score_ids?: string[]
          p_reputation_tier?: string
          p_search_query?: string
          p_sort_by?: string
          p_sport_id: string
        }
        Returns: {
          city: string
          display_name: string
          distance_meters: number
          first_name: string
          gender: string
          id: string
          last_name: string
          last_seen_at: string
          latitude: number
          longitude: number
          profile_picture_url: string
          rating_badge_status: string
          rating_is_certified: boolean
          rating_label: string
          rating_value: number
          reputation_is_public: boolean
          reputation_score: number
          reputation_tier: string
          total_count: number
        }[]
      }
      search_public_matches: {
        Args: {
          p_cost?: string
          p_court_status?: string
          p_date_range?: string
          p_duration?: string
          p_facility_id?: string
          p_favorites_only?: boolean
          p_format?: string
          p_gender?: string
          p_join_mode?: string
          p_latitude: number
          p_limit?: number
          p_longitude: number
          p_match_tier?: string
          p_match_type?: string
          p_max_distance_km: number
          p_offset?: number
          p_rating_score_ids?: string[]
          p_reputation_tier?: string
          p_search_query?: string
          p_skill_level?: string
          p_specific_date?: string
          p_specific_time?: string
          p_sport_id?: string
          p_spots_available?: string
          p_time_of_day?: string
          p_user_gender?: string
        }
        Returns: {
          distance_meters: number
          match_id: string
        }[]
      }
      search_public_matches_count: {
        Args: {
          p_cost?: string
          p_court_status?: string
          p_date_range?: string
          p_duration?: string
          p_facility_id?: string
          p_favorites_only?: boolean
          p_format?: string
          p_gender?: string
          p_join_mode?: string
          p_latitude: number
          p_longitude: number
          p_match_tier?: string
          p_match_type?: string
          p_max_distance_km?: number
          p_rating_score_ids?: string[]
          p_reputation_tier?: string
          p_search_query?: string
          p_skill_level?: string
          p_specific_date?: string
          p_specific_time?: string
          p_sport_id?: string
          p_spots_available?: string
          p_time_of_day?: string
          p_user_gender?: string
        }
        Returns: number
      }
      season_begin_paid_enrollment: {
        Args: { p_season_id: string; p_terms_version?: number }
        Returns: {
          amount_charged_cents: number
          credit_applied_cents: number
          currency: string
          entry_cents: number
          entry_tax_cents: number
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_tax_cents: number
          organizer_amount_cents: number
          organizer_id: string
          organizer_onboarded: boolean
          organizer_stripe_account_id: string
          payment_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          season_user_id: string
          service_fee_cents: number
        }[]
      }
      season_cancel: {
        Args: { p_reason: string; p_season_id: string; p_version_was: number }
        Returns: {
          cancelled_at: string | null
          cancelled_reason: string | null
          closed_at: string | null
          created_at: string
          currency: string
          end_date: string
          entry_fee_cents: number
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_standings: Json | null
          id: string
          league_id: string
          name: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          rules: Json
          rules_locked_at: string | null
          start_date: string
          status: Database["public"]["Enums"]["season_status"]
          updated_at: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "seasons"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      season_close: {
        Args: { p_season_id: string; p_version_was: number }
        Returns: {
          cancelled_at: string | null
          cancelled_reason: string | null
          closed_at: string | null
          created_at: string
          currency: string
          end_date: string
          entry_fee_cents: number
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_standings: Json | null
          id: string
          league_id: string
          name: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          rules: Json
          rules_locked_at: string | null
          start_date: string
          status: Database["public"]["Enums"]["season_status"]
          updated_at: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "seasons"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      season_close_preview: {
        Args: { p_season_id: string }
        Returns: {
          card_cents: number
          credit_cents: number
          currency: string
          paid_count: number
          will_refund: boolean
        }[]
      }
      season_create: {
        Args: {
          p_end_date: string
          p_entry_fee_cents?: number
          p_fee_payer?: Database["public"]["Enums"]["fee_payer_enum"]
          p_league_id: string
          p_name: string
          p_payout_timing?: Database["public"]["Enums"]["payout_timing_enum"]
          p_refund_cutoff_at?: string
          p_refund_partial_bps?: number
          p_refund_policy_kind?: Database["public"]["Enums"]["refund_policy_kind_enum"]
          p_rules_override?: Json
          p_start_date: string
        }
        Returns: {
          cancelled_at: string | null
          cancelled_reason: string | null
          closed_at: string | null
          created_at: string
          currency: string
          end_date: string
          entry_fee_cents: number
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_standings: Json | null
          id: string
          league_id: string
          name: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          rules: Json
          rules_locked_at: string | null
          start_date: string
          status: Database["public"]["Enums"]["season_status"]
          updated_at: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "seasons"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      season_enroll: {
        Args: { p_season_id: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          enrolled_at: string
          id: string
          invited_by: string | null
          season_id: string
          status: Database["public"]["Enums"]["season_member_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "season_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      season_fee_quote: {
        Args: { p_season_id: string }
        Returns: {
          credit_applicable_cents: number
          currency: string
          entry_cents: number
          entry_tax_cents: number
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_tax_cents: number
          organizer_receives_cents: number
          refund_cutoff_at: string
          refund_partial_bps: number
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          service_fee_cents: number
          total_cents: number
        }[]
      }
      season_open: {
        Args: { p_season_id: string; p_version_was: number }
        Returns: {
          cancelled_at: string | null
          cancelled_reason: string | null
          closed_at: string | null
          created_at: string
          currency: string
          end_date: string
          entry_fee_cents: number
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_standings: Json | null
          id: string
          league_id: string
          name: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          rules: Json
          rules_locked_at: string | null
          start_date: string
          status: Database["public"]["Enums"]["season_status"]
          updated_at: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "seasons"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      season_ranking_population: {
        Args: { p_season_id: string }
        Returns: {
          user_id: string
        }[]
      }
      season_ranking_roster: {
        Args: { p_season_id: string }
        Returns: {
          user_id: string
        }[]
      }
      season_removal_refund_preview: {
        Args: { p_season_id: string; p_user_id: string }
        Returns: {
          card_cents: number
          credit_cents: number
          currency: string
          refunded_cents: number
        }[]
      }
      season_remove_member: {
        Args: { p_season_member_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          enrolled_at: string
          id: string
          invited_by: string | null
          season_id: string
          status: Database["public"]["Enums"]["season_member_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "season_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      season_request_refund: {
        Args: { p_season_member_id: string; p_version_was: number }
        Returns: {
          currency: string
          entry_cents: number
          payment_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refundable_entry_cents: number
          released_transfer_id: string
          stripe_charge_id: string
          stripe_payment_intent_id: string
        }[]
      }
      season_update: {
        Args: { p_patch: Json; p_season_id: string; p_version_was: number }
        Returns: {
          cancelled_at: string | null
          cancelled_reason: string | null
          closed_at: string | null
          created_at: string
          currency: string
          end_date: string
          entry_fee_cents: number
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_standings: Json | null
          id: string
          league_id: string
          name: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          rules: Json
          rules_locked_at: string | null
          start_date: string
          status: Database["public"]["Enums"]["season_status"]
          updated_at: string
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "seasons"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      season_withdraw: {
        Args: { p_season_id: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          enrolled_at: string
          id: string
          invited_by: string | null
          season_id: string
          status: Database["public"]["Enums"]["season_member_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "season_members"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      seed_org_notification_defaults: {
        Args: { p_organization_id: string }
        Returns: undefined
      }
      send_admin_broadcast_push: {
        Args: {
          p_admin_ids?: string[]
          p_alert_type?: string
          p_message: string
          p_severity?: string
          p_title: string
        }
        Returns: Json
      }
      send_court_booking_nudges: { Args: never; Returns: number }
      send_last_minute_spot_pushes: { Args: never; Returns: number }
      send_pending_invite_reminders: { Args: never; Returns: number }
      send_play_rhythm_nudges: {
        Args: { p_local_hour?: number }
        Returns: number
      }
      send_recurring_court_open_alerts: { Args: never; Returns: number }
      send_unfilled_host_recovery: { Args: never; Returns: number }
      session_attach_match: {
        Args: { p_match_id: string; p_session_match_id: string }
        Returns: {
          court_id: string | null
          court_label: string | null
          created_at: string
          format: Database["public"]["Enums"]["entry_format"]
          id: string
          is_drill: boolean
          is_three_player: boolean
          locked: boolean
          match_id: string | null
          played_at: string | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          session_id: string
          status: Database["public"]["Enums"]["session_match_status"]
          team_a_user_ids: string[]
          team_b_user_ids: string[]
          updated_at: string
          version: number
          winner_team: Database["public"]["Enums"]["pairing_team"] | null
        }
        SetofOptions: {
          from: "*"
          to: "session_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_attach_match_pre_play: {
        Args: { p_match_id: string; p_session_match_id: string }
        Returns: undefined
      }
      session_cancel: {
        Args: {
          p_reason?: string
          p_session_id: string
          p_version_was?: number
        }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_confirm_presence: {
        Args: {
          p_partner_id?: string
          p_session_id: string
          p_status: Database["public"]["Enums"]["session_presence_status"]
        }
        Returns: {
          created_at: string
          guest_invited_by: string | null
          id: string
          is_guest: boolean
          preferred_partner_id: string | null
          responded_at: string | null
          session_id: string
          status: Database["public"]["Enums"]["session_presence_status"]
          updated_at: string
          user_id: string
          version: number
          waitlist_position: number | null
        }
        SetofOptions: {
          from: "*"
          to: "session_presence"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_contest_score: {
        Args: { p_session_match_id: string }
        Returns: {
          court_id: string | null
          court_label: string | null
          created_at: string
          format: Database["public"]["Enums"]["entry_format"]
          id: string
          is_drill: boolean
          is_three_player: boolean
          locked: boolean
          match_id: string | null
          played_at: string | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          session_id: string
          status: Database["public"]["Enums"]["session_match_status"]
          team_a_user_ids: string[]
          team_b_user_ids: string[]
          updated_at: string
          version: number
          winner_team: Database["public"]["Enums"]["pairing_team"] | null
        }
        SetofOptions: {
          from: "*"
          to: "session_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_contestable_scores: {
        Args: { p_session_id: string }
        Returns: {
          id: string
          score: string
        }[]
      }
      session_create: {
        Args: {
          p_capacity?: number
          p_duration_minutes?: number
          p_facility_id?: string
          p_name: string
          p_pairing_mode?: Database["public"]["Enums"]["pairing_mode"]
          p_play_window_ends_at?: string
          p_rounds?: number
          p_scheduled_at: string
          p_season_id: string
          p_timezone?: string
          p_venue_name?: string
        }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_create_series: {
        Args: {
          p_capacity?: number
          p_duration_minutes?: number
          p_facility_id?: string
          p_first_at: string
          p_name: string
          p_occurrences: number
          p_pairing_mode?: Database["public"]["Enums"]["pairing_mode"]
          p_repeat_every_days: number
          p_rounds?: number
          p_season_id: string
          p_timezone?: string
          p_venue_name?: string
          p_window_days?: number
        }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }[]
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      session_generate_sheet: {
        Args: { p_session_id: string; p_version_was: number }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_publish: {
        Args: {
          p_deadline?: string
          p_session_id: string
          p_version_was?: number
        }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_publish_sheet: {
        Args: { p_session_id: string; p_version_was: number }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_record_score: {
        Args: {
          p_score?: string
          p_session_match_id: string
          p_status?: Database["public"]["Enums"]["session_match_status"]
          p_version_was?: number
          p_winner_team: Database["public"]["Enums"]["pairing_team"]
        }
        Returns: {
          court_id: string | null
          court_label: string | null
          created_at: string
          format: Database["public"]["Enums"]["entry_format"]
          id: string
          is_drill: boolean
          is_three_player: boolean
          locked: boolean
          match_id: string | null
          played_at: string | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          session_id: string
          status: Database["public"]["Enums"]["session_match_status"]
          team_a_user_ids: string[]
          team_b_user_ids: string[]
          updated_at: string
          version: number
          winner_team: Database["public"]["Enums"]["pairing_team"] | null
        }
        SetofOptions: {
          from: "*"
          to: "session_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_regenerate_sheet: {
        Args: { p_session_id: string; p_version_was: number }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_remind_pending: {
        Args: { p_session_id: string }
        Returns: number
      }
      session_set_match_lock: {
        Args: {
          p_locked: boolean
          p_session_match_id: string
          p_version_was: number
        }
        Returns: {
          court_id: string | null
          court_label: string | null
          created_at: string
          format: Database["public"]["Enums"]["entry_format"]
          id: string
          is_drill: boolean
          is_three_player: boolean
          locked: boolean
          match_id: string | null
          played_at: string | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          session_id: string
          status: Database["public"]["Enums"]["session_match_status"]
          team_a_user_ids: string[]
          team_b_user_ids: string[]
          updated_at: string
          version: number
          winner_team: Database["public"]["Enums"]["pairing_team"] | null
        }
        SetofOptions: {
          from: "*"
          to: "session_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_swap_player: {
        Args: {
          p_match_id: string
          p_session_id: string
          p_user_in: string
          p_user_out: string
          p_version_was: number
        }
        Returns: {
          allow_guests: boolean
          cancelled_at: string | null
          cancelled_reason: string | null
          capacity: number | null
          completed_at: string | null
          confirm_reminder_sent_at: string | null
          confirmation_deadline_at: string | null
          created_at: string
          duration_minutes: number
          facility_id: string | null
          formats_allowed: Database["public"]["Enums"]["entry_format"][]
          id: string
          match_format: Database["public"]["Enums"]["match_format"] | null
          name: string
          odd_cardinality_mode: Database["public"]["Enums"]["odd_cardinality_mode"]
          pairing_mode: Database["public"]["Enums"]["pairing_mode"]
          play_window_ends_at: string | null
          points_per_game: number | null
          published_at: string | null
          rounds: number
          scheduled_at: string
          season_id: string
          sheet_published_at: string | null
          status: Database["public"]["Enums"]["session_status"]
          timezone: string
          updated_at: string
          venue_name: string | null
          version: number
        }
        SetofOptions: {
          from: "*"
          to: "sessions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      session_withdraw_member: {
        Args: { p_session_id: string; p_user_id: string; p_version_was: number }
        Returns: {
          created_at: string
          guest_invited_by: string | null
          id: string
          is_guest: boolean
          preferred_partner_id: string | null
          responded_at: string | null
          session_id: string
          status: Database["public"]["Enums"]["session_presence_status"]
          updated_at: string
          user_id: string
          version: number
          waitlist_position: number | null
        }
        SetofOptions: {
          from: "*"
          to: "session_presence"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      set_active_conversation: {
        Args: { p_conversation_id: string }
        Returns: undefined
      }
      set_profile_utm: {
        Args: { p_player_id: string; p_utm: Json }
        Returns: undefined
      }
      shares_active_network_of_type: {
        Args: {
          p_network_type_name: string
          p_player_a: string
          p_player_b: string
        }
        Returns: boolean
      }
      snapshot_acceptable_age: { Args: { slot_start: string }; Returns: string }
      snapshot_cleanup_expired: { Args: never; Returns: number }
      snapshot_compat_supply: { Args: never; Returns: number }
      snapshot_discovery_fatigue: {
        Args: { p_as_of?: string }
        Returns: number
      }
      snapshot_facilities_needing_refresh: {
        Args: { p_facility_ids: string[] }
        Returns: {
          facility_id: string
        }[]
      }
      snapshot_needs_refresh: {
        Args: { p_facility_id: string }
        Returns: boolean
      }
      snapshot_prewarm_facility_ids: {
        Args: { p_limit?: number }
        Returns: string[]
      }
      snapshot_record_refresh_error: {
        Args: { p_error: string; p_facility_id: string; p_source: string }
        Returns: undefined
      }
      snapshot_replace_facility_rows: {
        Args: { p_facility_id: string; p_rows: Json; p_source: string }
        Returns: {
          rows_written: number
          status: string
        }[]
      }
      snapshot_try_lock_facility: {
        Args: { p_facility_id: string }
        Returns: boolean
      }
      sport_board_month: {
        Args: { p_at?: string; p_market_id: string; p_viewer_id: string }
        Returns: string
      }
      sport_ranked_board: {
        Args: { p_month: string; p_sport_id: string }
        Returns: {
          games: number
          player_id: string
          rank: number
        }[]
      }
      submit_match_result_for_match: {
        Args: {
          p_match_id: string
          p_partner_id?: string
          p_sets: Json
          p_submitted_by: string
          p_winning_team: number
        }
        Returns: string
      }
      suspension_reason_label: {
        Args: { p_code: string; p_fr: boolean }
        Returns: string
      }
      take_request_slot: {
        Args: {
          p_bucket: string
          p_limit: number
          p_visitor: string
          p_window_seconds: number
        }
        Returns: boolean
      }
      tournament_accept_invite: {
        Args: { p_partner_id?: string; p_tournament_id: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_add_co_organizer: {
        Args: { p_tournament_id: string; p_user_id: string }
        Returns: {
          added_at: string
          added_by: string
          tournament_id: string
          user_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "tournament_co_organizers"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      tournament_approve_registration: {
        Args: { p_registration_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_archive: {
        Args: { p_tournament_id: string; p_version_was: number }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_attach_match: {
        Args: { p_match_id: string; p_tournament_match_id: string }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_attach_match_pre_play: {
        Args: { p_match_id: string; p_tournament_match_id: string }
        Returns: undefined
      }
      tournament_begin_paid_registration: {
        Args: {
          p_partner_user_id?: string
          p_terms_version?: number
          p_tournament_id: string
        }
        Returns: {
          amount_charged_cents: number
          credit_applied_cents: number
          currency: string
          entry_cents: number
          entry_tax_cents: number
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_tax_cents: number
          organizer_amount_cents: number
          organizer_id: string
          organizer_onboarded: boolean
          organizer_stripe_account_id: string
          payment_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          registration_id: string
          service_fee_cents: number
        }[]
      }
      tournament_cancel: {
        Args: {
          p_reason: string
          p_tournament_id: string
          p_version_was: number
        }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_close_registration: {
        Args: { p_tournament_id: string; p_version_was: number }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_contest_score: {
        Args: { p_tournament_match_id: string }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_contestable_scores: {
        Args: { p_tournament_id: string }
        Returns: {
          id: string
          score: string
        }[]
      }
      tournament_create: {
        Args: {
          p_bracket_type?: Database["public"]["Enums"]["bracket_type"]
          p_city?: string
          p_description?: string
          p_end_date: string
          p_entry_format?: Database["public"]["Enums"]["entry_format"]
          p_facility_id?: string
          p_fee?: Json
          p_logo_url?: string
          p_match_format?: Database["public"]["Enums"]["match_format"]
          p_max_participants: number
          p_max_rating?: number
          p_min_rating?: number
          p_name: string
          p_network_id?: string
          p_points_per_game?: number
          p_pool_size?: number
          p_prize_money_cents?: number
          p_qualifiers_per_pool?: number
          p_registration_closes_at?: string
          p_registration_mode?: Database["public"]["Enums"]["tournament_registration_mode"]
          p_registration_opens_at?: string
          p_rules?: string
          p_sport_id: string
          p_start_date: string
          p_venue_address?: string
          p_venue_name?: string
          p_visibility?: Database["public"]["Enums"]["tournament_visibility"]
        }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_extend_match_deadline: {
        Args: {
          p_deadline_at: string
          p_reason?: string
          p_tournament_match_id: string
        }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_fee_quote: {
        Args: { p_tournament_id: string }
        Returns: {
          credit_applicable_cents: number
          currency: string
          entry_cents: number
          entry_tax_cents: number
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_tax_cents: number
          organizer_receives_cents: number
          refund_cutoff_at: string
          refund_partial_bps: number
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          service_fee_cents: number
          total_cents: number
        }[]
      }
      tournament_forfeit_registration: {
        Args: {
          p_reason?: string
          p_registration_id: string
          p_version_was: number
        }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_generate_bracket: {
        Args: { p_tournament_id: string; p_version_was: number }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      tournament_generate_knockout: {
        Args: { p_tournament_id: string; p_version_was: number }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      tournament_generate_pools: {
        Args: { p_tournament_id: string; p_version_was: number }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      tournament_get_by_invite_token: {
        Args: { p_token: string }
        Returns: Json
      }
      tournament_invite_get_or_create: {
        Args: { p_tournament_id: string }
        Returns: {
          created_at: string
          created_by: string
          expires_at: string | null
          id: string
          kind: string
          label: string | null
          max_uses: number | null
          revoked_at: string | null
          token: string
          tournament_id: string
          uses: number
        }
        SetofOptions: {
          from: "*"
          to: "tournament_invite_links"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_invite_players: {
        Args: { p_tournament_id: string; p_user_ids: string[] }
        Returns: number
      }
      tournament_invite_reset: {
        Args: { p_tournament_id: string }
        Returns: {
          created_at: string
          created_by: string
          expires_at: string | null
          id: string
          kind: string
          label: string | null
          max_uses: number | null
          revoked_at: string | null
          token: string
          tournament_id: string
          uses: number
        }
        SetofOptions: {
          from: "*"
          to: "tournament_invite_links"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_is_public: {
        Args: { p_tournament_id: string }
        Returns: boolean
      }
      tournament_join_via_invite: {
        Args: { p_partner_id?: string; p_token: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_my_result: {
        Args: { p_tournament_id: string }
        Returns: {
          avatar_url: string
          best_win_name: string
          best_win_seed: number
          display_name: string
          field_size: number
          forfeited: boolean
          losses: number
          partner_name: string
          placement: string
          points: number
          pool_letter: string
          pool_rank: number
          referral_code: string
          registration_id: string
          seed_rank: number
          stage: string
          tournament_id: string
          user_id: string
          wins: number
        }[]
      }
      tournament_open_registration: {
        Args: { p_tournament_id: string; p_version_was: number }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_override_score: {
        Args: {
          p_outcome?: Database["public"]["Enums"]["tournament_match_status"]
          p_score?: string
          p_tournament_match_id: string
          p_winner_registration_id?: string
        }
        Returns: {
          bracket_side: string
          court_id: string | null
          created_at: string
          deadline_nudge12_at: string | null
          deadline_nudge48_at: string | null
          deadline_override_at: string | null
          id: string
          loser_next_match_id: string | null
          match_id: string | null
          match_position: number
          next_match_id: string | null
          next_match_slot: number | null
          played_at: string | null
          player1_is_bye: boolean
          player1_registration_id: string | null
          player2_is_bye: boolean
          player2_registration_id: string | null
          pool_number: number | null
          round_number: number
          scheduled_at: string | null
          score: string | null
          status: Database["public"]["Enums"]["tournament_match_status"]
          tournament_id: string
          updated_at: string
          version: number
          winner_registration_id: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_matches"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_pool_standings: {
        Args: { p_tournament_id: string }
        Returns: {
          eligible: boolean
          games_lost: number
          games_won: number
          partner_user_id: string
          pool_number: number
          pool_rank: number
          registration_id: string
          sets_lost: number
          sets_won: number
          settled: number
          user_id: string
          wins: number
          withdrawn: boolean
        }[]
      }
      tournament_preview_bracket: {
        Args: { p_tournament_id: string }
        Returns: {
          is_phantom: boolean
          match_position: number
          player1_is_bye: boolean
          player1_registration_id: string
          player2_is_bye: boolean
          player2_registration_id: string
          round_number: number
          status: Database["public"]["Enums"]["tournament_match_status"]
          winner_registration_id: string
        }[]
      }
      tournament_preview_pools: {
        Args: { p_tournament_id: string }
        Returns: {
          partner_user_id: string
          pool_number: number
          registration_id: string
          seed_rank: number
          slot: number
          user_id: string
        }[]
      }
      tournament_ranked_board: {
        Args: {
          p_board?: string
          p_level_filter?: string
          p_rating_score_id?: string
          p_season_id: string
          p_sport_id: string
        }
        Returns: {
          events_played: number
          points: number
          rank: number
          user_id: string
        }[]
      }
      tournament_register: {
        Args: { p_partner_id?: string; p_tournament_id: string }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_removal_refund_preview: {
        Args: { p_registration_id: string }
        Returns: {
          card_cents: number
          credit_cents: number
          currency: string
          refunded_cents: number
        }[]
      }
      tournament_remove_co_organizer: {
        Args: { p_tournament_id: string; p_user_id: string }
        Returns: {
          added_at: string
          added_by: string
          tournament_id: string
          user_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "tournament_co_organizers"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      tournament_remove_registration: {
        Args: { p_registration_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_reopen_registration: {
        Args: { p_tournament_id: string; p_version_was: number }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_request_refund: {
        Args: { p_registration_id: string; p_version_was: number }
        Returns: {
          currency: string
          entry_cents: number
          payment_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          refundable_entry_cents: number
          released_transfer_id: string
          stripe_charge_id: string
          stripe_payment_intent_id: string
        }[]
      }
      tournament_result_for_share: {
        Args: { p_registration_id: string }
        Returns: {
          avatar_url: string
          best_win_name: string
          best_win_seed: number
          display_name: string
          field_size: number
          forfeited: boolean
          losses: number
          partner_name: string
          placement: string
          points: number
          pool_letter: string
          pool_rank: number
          referral_code: string
          registration_id: string
          seed_rank: number
          stage: string
          tournament_id: string
          user_id: string
          wins: number
        }[]
      }
      tournament_revoke_invite: {
        Args: { p_registration_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_seed_suggestions: {
        Args: { p_tournament_id: string }
        Returns: {
          circuit_points: number
          circuit_rank: number
          rating: number
          registration_id: string
          seed_rank: number
          suggested_seed: number
        }[]
      }
      tournament_series_champions: {
        Args: { p_name_prefix: string }
        Returns: {
          champion_avatar_url: string
          champion_name: string
          champion_partner_user_id: string
          champion_user_id: string
          completed_at: string
          tournament_id: string
          tournament_name: string
        }[]
      }
      tournament_set_round_deadlines: {
        Args: { p_rounds: Json; p_tournament_id: string }
        Returns: {
          bracket_side: string
          created_at: string
          deadline_at: string
          round_number: number
          tournament_id: string
          updated_at: string
        }[]
        SetofOptions: {
          from: "*"
          to: "tournament_round_deadlines"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      tournament_set_seeding_mode: {
        Args: { p_mode: string; p_tournament_id: string; p_version_was: number }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_set_seeds: {
        Args: {
          p_ordered_registration_ids: string[]
          p_tournament_id: string
          p_version_was: number
        }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      tournament_submit_phase_availability: {
        Args: {
          p_bracket_side: string
          p_grid?: Json
          p_outcome: string
          p_round_number: number
          p_timezone?: string
          p_tournament_id: string
        }
        Returns: {
          bracket_side: string
          grid_snapshot: Json
          hours_in_window: number
          outcome: string
          player_id: string
          responded_at: string
          round_number: number
          tournament_id: string
        }
        SetofOptions: {
          from: "*"
          to: "tournament_phase_availability"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_unarchive: {
        Args: { p_tournament_id: string; p_version_was: number }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_update: {
        Args: { p_patch: Json; p_tournament_id: string; p_version_was: number }
        Returns: {
          archived_at: string | null
          bracket_locked_at: string | null
          bracket_type: Database["public"]["Enums"]["bracket_type"]
          cancelled_at: string | null
          cancelled_reason: string | null
          categories: string[]
          city: string | null
          completed_at: string | null
          created_at: string
          currency: string
          description: string | null
          draw_nudged_at: string | null
          end_date: string
          entry_fee_cents: number
          entry_format: Database["public"]["Enums"]["entry_format"]
          entry_tax_mode: Database["public"]["Enums"]["entry_tax_mode_enum"]
          facility_id: string | null
          fee_cap_cents_override: number | null
          fee_flat_cents_override: number | null
          fee_payer: Database["public"]["Enums"]["fee_payer_enum"]
          fee_pct_bps_override: number | null
          final_set_tiebreak: Database["public"]["Enums"]["final_set_tiebreak"]
          games_per_set: number
          id: string
          knockout_nudged_at: string | null
          latitude: number | null
          level: string | null
          logo_url: string | null
          longitude: number | null
          market_id: string | null
          match_format: Database["public"]["Enums"]["match_format"]
          max_participants: number
          max_rating: number | null
          max_seeds: number
          min_availability_hours: number | null
          min_rating: number | null
          min_reputation: number | null
          name: string
          network_id: string | null
          organizer_display_name: string | null
          organizer_id: string
          payout_timing: Database["public"]["Enums"]["payout_timing_enum"]
          points_per_game: number | null
          pool_size: number | null
          prize_is_prorated: boolean
          prize_money_cents: number | null
          prize_top_share_bps: number | null
          qualifiers_per_pool: number | null
          ranking_draw_size: number | null
          ranking_multiplier: number | null
          ranking_points_ceiling: number | null
          refund_cutoff_at: string | null
          refund_partial_bps: number | null
          refund_policy_kind: Database["public"]["Enums"]["refund_policy_kind_enum"]
          registration_closes_at: string | null
          registration_mode: Database["public"]["Enums"]["tournament_registration_mode"]
          registration_opens_at: string | null
          rules: string | null
          scheduling_funnel_enabled: boolean
          seeding_enabled: boolean
          seeding_mode: string
          sport_id: string
          start_date: string
          status: Database["public"]["Enums"]["tournament_status"]
          surface: string | null
          updated_at: string
          venue_address: string | null
          venue_name: string | null
          version: number
          visibility: Database["public"]["Enums"]["tournament_visibility"]
        }
        SetofOptions: {
          from: "*"
          to: "tournaments"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      tournament_withdraw: {
        Args: { p_registration_id: string; p_version_was: number }
        Returns: {
          approved_at: string | null
          approved_by: string | null
          bracket_position: number | null
          created_at: string
          forfeited_at: string | null
          id: string
          invited_by: string | null
          notes: string | null
          partner_user_id: string | null
          partnership_id: string | null
          registered_at: string
          seed_rank: number | null
          self_declared_rank: number | null
          status: Database["public"]["Enums"]["registration_status"]
          terms_accepted_at: string | null
          terms_version: number | null
          tournament_id: string
          updated_at: string
          user_id: string
          version: number
          withdrawn_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "tournament_registrations"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      trigger_weekly_match_generation: {
        Args: never
        Returns: {
          matches_created: number
          player_id: string
          player_name: string
        }[]
      }
      unregister_admin_device: {
        Args: { p_admin_id: string; p_push_token: string }
        Returns: boolean
      }
      update_admin_setting: {
        Args: { p_key: string; p_value: Json }
        Returns: Json
      }
      update_registration_paid_amount: {
        Args: { p_registration_id: string }
        Returns: number
      }
      validate_and_create_match_from_email_invite: {
        Args: {
          p_caller_id: string
          p_end_time: string
          p_facility_id: string
          p_match_date: string
          p_opponent_id: string
          p_sport_id: string
          p_start_time: string
          p_timezone?: string
        }
        Returns: Json
      }
      withdraw_match_time_suggestion: {
        Args: { p_suggestion_id: string }
        Returns: string
      }
    }
    Enums: {
      account_status:
        | "active"
        | "suspended"
        | "deleted"
        | "pending_verification"
      admin_action_type_enum:
        | "view"
        | "create"
        | "update"
        | "delete"
        | "ban"
        | "unban"
        | "export"
        | "login"
        | "logout"
        | "settings_change"
        | "send"
      admin_entity_type_enum:
        | "player"
        | "profile"
        | "match"
        | "organization"
        | "facility"
        | "report"
        | "conversation"
        | "network"
        | "admin"
        | "system"
        | "email_broadcast"
        | "referral_contest"
      admin_role_enum: "super_admin" | "moderator" | "support" | "analyst"
      app_role_enum: "player" | "organization_member" | "admin"
      audit_scope:
        | "tournament"
        | "league"
        | "season"
        | "session"
        | "tournament_match"
        | "session_match"
        | "registration"
        | "membership"
      availability_block_type_enum:
        | "manual"
        | "maintenance"
        | "holiday"
        | "weather"
        | "private_event"
      availability_enum:
        | "available"
        | "unavailable"
        | "maintenance"
        | "reserved"
        | "under_maintenance"
        | "closed"
      badge_status_enum: "self_declared" | "certified" | "disputed"
      ban_type_enum: "temporary" | "permanent"
      booking_status:
        | "pending"
        | "confirmed"
        | "cancelled"
        | "completed"
        | "no_show"
        | "awaiting_approval"
      booking_type_enum: "player" | "program_session" | "maintenance"
      bracket_type:
        | "single_elimination"
        | "double_elimination"
        | "pool_knockout"
      cancellation_reason_enum:
        | "weather"
        | "court_unavailable"
        | "emergency"
        | "other"
        | "bad_timing"
        | "too_far"
        | "skill_mismatch"
        | "dont_know_player"
        | "cost"
        | "changed_mind"
      conversation_type:
        | "direct"
        | "group"
        | "match"
        | "announcement"
        | "group_chat"
        | "player_group"
        | "community"
        | "club"
        | "tournament"
      cost_split_type_enum: "host_pays" | "split_equal" | "custom"
      country_enum: "Canada" | "United States"
      court_status_enum: "reserved" | "to_reserve"
      court_surface: "hard" | "clay" | "grass" | "carpet" | "synthetic"
      court_type: "indoor" | "outdoor" | "covered"
      day_enum:
        | "monday"
        | "tuesday"
        | "wednesday"
        | "thursday"
        | "friday"
        | "saturday"
        | "sunday"
      day_of_week:
        | "monday"
        | "tuesday"
        | "wednesday"
        | "thursday"
        | "friday"
        | "saturday"
        | "sunday"
      delivery_channel_enum: "email" | "sms" | "push"
      delivery_status_enum:
        | "pending"
        | "success"
        | "failed"
        | "skipped_preference"
        | "skipped_missing_contact"
      distance_unit_enum: "km" | "mi"
      entry_format: "singles" | "doubles" | "mixed_doubles"
      entry_tax_mode_enum: "none" | "included" | "added"
      facility_contact_type_enum:
        | "general"
        | "reservation"
        | "maintenance"
        | "other"
      facility_report_reason_enum:
        | "wrong_address"
        | "incorrect_hours"
        | "wrong_court_count"
        | "wrong_surface_types"
        | "outdated_contact_info"
        | "wrong_amenities"
        | "booking_rules"
        | "permanently_closed"
        | "other"
      facility_type_enum:
        | "park"
        | "club"
        | "indoor_center"
        | "private"
        | "other"
        | "community_club"
        | "municipal"
        | "university"
        | "school"
        | "community_center"
      fee_payer_enum: "player_pays" | "organizer_absorbs"
      file_type_enum: "image" | "video" | "document" | "audio" | "other"
      final_set_tiebreak: "none" | "standard_7pt" | "super_tb_10pt"
      gender_enum: "male" | "female" | "other"
      invite_source_enum:
        | "manual"
        | "auto_match"
        | "invite_list"
        | "mailing_list"
        | "growth_prompt"
      invite_status_enum:
        | "pending"
        | "sent"
        | "accepted"
        | "expired"
        | "bounced"
        | "cancelled"
      league_member_status: "active" | "pending" | "suspended" | "inactive"
      league_role: "organizer" | "co_organizer" | "member"
      league_status: "active" | "paused" | "closed"
      locale_enum: "en-US" | "en-CA" | "fr-CA" | "fr-FR"
      location_type_enum: "facility" | "custom" | "tbd"
      lt_payment_status_enum:
        | "pending"
        | "succeeded"
        | "refunded"
        | "partially_refunded"
        | "failed"
        | "cancelled"
      market_status_enum: "waitlist" | "beta" | "live"
      match_duration_enum: "30" | "60" | "90" | "120" | "custom"
      match_format:
        | "one_set"
        | "two_of_three"
        | "three_of_five"
        | "pickleball_to_11"
        | "pickleball_to_15"
        | "pickleball_to_21"
      match_format_enum: "singles" | "doubles"
      match_join_mode_enum: "direct" | "request"
      match_outcome_enum: "played" | "mutual_cancel" | "opponent_no_show"
      match_participant_status_enum:
        | "pending"
        | "requested"
        | "joined"
        | "declined"
        | "left"
        | "kicked"
        | "waitlisted"
        | "refused"
        | "cancelled"
      match_report_priority_enum: "high" | "medium" | "low"
      match_report_reason_enum:
        | "harassment"
        | "unsportsmanlike"
        | "safety"
        | "misrepresented_level"
        | "inappropriate"
      match_report_status_enum:
        | "pending"
        | "reviewed"
        | "dismissed"
        | "action_taken"
      match_type_enum: "casual" | "competitive" | "both"
      match_visibility_enum: "public" | "private"
      member_role: "owner" | "admin" | "manager" | "staff" | "member"
      member_status: "active" | "inactive" | "pending" | "suspended"
      message_status: "sent" | "delivered" | "read" | "failed"
      network_member_request_type:
        | "direct_add"
        | "join_request"
        | "member_referral"
        | "invite_code"
      network_member_role_enum: "member" | "moderator"
      network_member_status: "active" | "pending" | "blocked" | "removed"
      network_visibility: "public" | "private" | "friends" | "club"
      notification_priority_enum: "low" | "normal" | "high" | "urgent"
      notification_status: "unread" | "read" | "archived"
      notification_type:
        | "match_request"
        | "match_confirmation"
        | "match_cancellation"
        | "message"
        | "friend_request"
        | "system"
      notification_type_enum:
        | "match_invitation"
        | "reminder"
        | "payment"
        | "support"
        | "chat"
        | "system"
        | "match_join_request"
        | "match_join_accepted"
        | "match_join_rejected"
        | "match_player_joined"
        | "match_cancelled"
        | "match_updated"
        | "match_starting_soon"
        | "match_completed"
        | "player_kicked"
        | "player_left"
        | "new_message"
        | "friend_request"
        | "rating_verified"
        | "feedback_request"
        | "score_confirmation"
        | "feedback_reminder"
        | "booking_created"
        | "booking_cancelled_by_player"
        | "booking_modified"
        | "new_member_joined"
        | "member_left"
        | "member_role_changed"
        | "payment_received"
        | "payment_failed"
        | "refund_processed"
        | "daily_summary"
        | "weekly_report"
        | "booking_confirmed"
        | "booking_reminder"
        | "booking_cancelled_by_org"
        | "membership_approved"
        | "org_announcement"
        | "match_new_available"
        | "program_registration_confirmed"
        | "program_registration_cancelled"
        | "program_session_reminder"
        | "program_session_cancelled"
        | "program_waitlist_promoted"
        | "program_payment_due"
        | "program_payment_received"
        | "match_check_in_available"
        | "match_spot_opened"
        | "community_join_request"
        | "community_join_accepted"
        | "community_join_rejected"
        | "network_deleted"
        | "reference_request_received"
        | "reference_request_accepted"
        | "reference_request_declined"
        | "nearby_match_available"
        | "morning_digest"
        | "payouts_setup_required"
        | "payouts_released"
        | "payouts_expired_refunded"
        | "reimbursement_received"
        | "reimbursement_all_received"
        | "availability_refresh_reminder"
        | "match_time_suggested"
        | "match_time_suggestion_accepted"
        | "match_time_suggestion_declined"
        | "admin_broadcast"
        | "tournament_partner_registered"
        | "tournament_partner_withdrew"
        | "tournament_registration_received"
        | "tournament_registration_approved"
        | "tournament_registration_removed"
        | "tournament_bracket_published"
        | "tournament_match_completed"
        | "tournament_updated"
        | "tournament_cancelled"
        | "tournament_completed"
        | "session_published"
        | "season_closed"
        | "tournament_invitation"
        | "league_invitation"
        | "league_member_request"
        | "league_member_approved"
        | "session_confirm_reminder"
        | "tournament_match_ready"
        | "session_cancelled"
        | "season_cancelled"
        | "court_booking_nudge"
        | "match_last_minute_spots"
        | "match_unfilled_recovery"
        | "play_rhythm_nudge"
        | "tournament_registration_open"
        | "league_member_rejected"
        | "tournament_deadline_changed"
        | "tournament_round_deadline_soon"
        | "tournament_deadline_extended"
        | "tournament_match_walkover"
        | "tournament_dispute_escalated"
        | "tournament_pool_eliminated"
        | "tournament_action_required"
        | "tournament_registration_closing_soon"
        | "recurring_court_opened"
        | "tournament_match_cancelled"
        | "reference_request_dismissed"
        | "account_suspended"
        | "session_score_contested"
        | "season_member_removed"
      odd_cardinality_mode: "bye" | "three_player" | "drill"
      opponent_level_assessment_enum: "below" | "at" | "above"
      organization_nature_enum: "public" | "private"
      organization_type:
        | "club"
        | "facility"
        | "league"
        | "academy"
        | "association"
      organization_type_enum: "club" | "municipality" | "city" | "association"
      pairing_mode:
        | "random"
        | "by_rank"
        | "avoid_repeat"
        | "swiss"
        | "balanced_doubles"
        | "manual"
      pairing_team: "a" | "b"
      payment_method:
        | "credit_card"
        | "debit_card"
        | "paypal"
        | "cash"
        | "bank_transfer"
      payment_plan_enum: "full" | "installment"
      payment_status: "pending" | "completed" | "failed" | "refunded"
      payout_timing_enum: "hold_until_event_end" | "pay_as_you_go"
      play_attribute_enum:
        | "serve_speed_and_placement"
        | "net_play"
        | "court_coverage"
        | "forehand_power"
        | "shot_selection"
        | "spin_control"
      play_style_enum:
        | "counterpuncher"
        | "aggressive_baseliner"
        | "serve_and_volley"
        | "all_court"
      playing_hand: "left" | "right" | "both"
      playing_hand_enum: "right" | "left" | "both"
      program_status_enum: "draft" | "published" | "cancelled" | "completed"
      program_type_enum: "program" | "lesson"
      proof_auto_flag_status_enum:
        | "pending"
        | "plausible"
        | "implausible"
        | "skipped"
        | "error"
      proof_report_reason_enum:
        | "fake_proof"
        | "misleading"
        | "outdated"
        | "stolen_content"
        | "other"
      proof_status_enum: "pending" | "approved" | "rejected"
      proof_type_enum: "external_link" | "file"
      rating_certification_method_enum:
        | "admin"
        | "external_rating"
        | "proof"
        | "referrals"
      rating_request_status_enum:
        | "pending"
        | "completed"
        | "declined"
        | "expired"
        | "cancelled"
        | "dismissed"
      rating_source_type:
        | "self_reported"
        | "api_verified"
        | "peer_verified"
        | "admin_verified"
        | "reference_verified"
      rating_system_code_enum:
        | "ntrp"
        | "utr"
        | "self_tennis"
        | "dupr"
        | "self_pickle"
      refund_policy_kind_enum: "full" | "partial" | "none"
      registration_payment_status_enum:
        | "pending"
        | "succeeded"
        | "failed"
        | "refunded"
        | "cancelled"
      registration_status:
        | "registered"
        | "pending"
        | "waitlisted"
        | "withdrawn"
        | "disqualified"
        | "payment_pending"
      registration_status_enum:
        | "pending"
        | "confirmed"
        | "cancelled"
        | "refunded"
      report_reason:
        | "inappropriate_behavior"
        | "harassment"
        | "spam"
        | "cheating"
        | "other"
      report_status: "pending" | "under_review" | "resolved" | "dismissed"
      report_status_enum:
        | "pending"
        | "under_review"
        | "dismissed"
        | "action_taken"
        | "escalated"
      report_type_enum:
        | "harassment"
        | "cheating"
        | "inappropriate_content"
        | "spam"
        | "impersonation"
        | "no_show"
        | "unsportsmanlike"
        | "safety"
        | "misrepresented_level"
        | "other"
      reputation_event_type:
        | "match_completed"
        | "match_no_show"
        | "match_ghosted"
        | "match_on_time"
        | "match_late"
        | "match_cancelled_early"
        | "match_cancelled_late"
        | "match_repeat_opponent"
        | "review_received_5star"
        | "review_received_4star"
        | "review_received_3star"
        | "review_received_2star"
        | "review_received_1star"
        | "report_received"
        | "report_dismissed"
        | "report_upheld"
        | "warning_issued"
        | "suspension_lifted"
        | "peer_rating_given"
        | "first_match_bonus"
        | "feedback_submitted"
        | "match_left_late"
        | "tournament_unresponsive"
      reputation_tier: "unknown" | "bronze" | "silver" | "gold" | "platinum"
      role_enum: "admin" | "staff" | "player" | "coach" | "owner"
      score_validation_status: "pending_validation" | "validated" | "rejected"
      season_member_status:
        | "pending"
        | "enrolled"
        | "withdrawn"
        | "payment_pending"
        | "disqualified"
      season_status: "draft" | "open" | "closed" | "cancelled"
      session_match_status:
        | "pending"
        | "in_progress"
        | "completed"
        | "retired"
        | "walkover"
        | "disputed"
        | "cancelled"
      session_presence_status:
        | "confirmed"
        | "declined"
        | "pending"
        | "waitlisted"
      session_status:
        | "draft"
        | "published"
        | "in_progress"
        | "completed"
        | "cancelled"
      share_channel_enum:
        | "sms"
        | "email"
        | "whatsapp"
        | "share_sheet"
        | "copy_link"
      share_status_enum:
        | "pending"
        | "sent"
        | "viewed"
        | "accepted"
        | "expired"
        | "cancelled"
      skill_level: "beginner" | "intermediate" | "advanced" | "professional"
      storage_provider_enum: "supabase" | "backblaze"
      surface_type_enum:
        | "hard"
        | "clay"
        | "grass"
        | "synthetic"
        | "carpet"
        | "concrete"
        | "asphalt"
      time_period: "morning" | "afternoon" | "evening" | "night"
      tournament_match_status:
        | "pending"
        | "in_progress"
        | "completed"
        | "retired"
        | "walkover"
        | "disputed"
        | "cancelled"
      tournament_registration_mode: "open" | "invite_only" | "approval"
      tournament_status:
        | "draft"
        | "registration_open"
        | "registration_closed"
        | "in_progress"
        | "completed"
        | "cancelled"
        | "archived"
      tournament_visibility: "public" | "private" | "community"
      user_role: "player" | "admin" | "super_admin"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  graphql_public: {
    Enums: {},
  },
  public: {
    Enums: {
      account_status: [
        "active",
        "suspended",
        "deleted",
        "pending_verification",
      ],
      admin_action_type_enum: [
        "view",
        "create",
        "update",
        "delete",
        "ban",
        "unban",
        "export",
        "login",
        "logout",
        "settings_change",
        "send",
      ],
      admin_entity_type_enum: [
        "player",
        "profile",
        "match",
        "organization",
        "facility",
        "report",
        "conversation",
        "network",
        "admin",
        "system",
        "email_broadcast",
        "referral_contest",
      ],
      admin_role_enum: ["super_admin", "moderator", "support", "analyst"],
      app_role_enum: ["player", "organization_member", "admin"],
      audit_scope: [
        "tournament",
        "league",
        "season",
        "session",
        "tournament_match",
        "session_match",
        "registration",
        "membership",
      ],
      availability_block_type_enum: [
        "manual",
        "maintenance",
        "holiday",
        "weather",
        "private_event",
      ],
      availability_enum: [
        "available",
        "unavailable",
        "maintenance",
        "reserved",
        "under_maintenance",
        "closed",
      ],
      badge_status_enum: ["self_declared", "certified", "disputed"],
      ban_type_enum: ["temporary", "permanent"],
      booking_status: [
        "pending",
        "confirmed",
        "cancelled",
        "completed",
        "no_show",
        "awaiting_approval",
      ],
      booking_type_enum: ["player", "program_session", "maintenance"],
      bracket_type: [
        "single_elimination",
        "double_elimination",
        "pool_knockout",
      ],
      cancellation_reason_enum: [
        "weather",
        "court_unavailable",
        "emergency",
        "other",
        "bad_timing",
        "too_far",
        "skill_mismatch",
        "dont_know_player",
        "cost",
        "changed_mind",
      ],
      conversation_type: [
        "direct",
        "group",
        "match",
        "announcement",
        "group_chat",
        "player_group",
        "community",
        "club",
        "tournament",
      ],
      cost_split_type_enum: ["host_pays", "split_equal", "custom"],
      country_enum: ["Canada", "United States"],
      court_status_enum: ["reserved", "to_reserve"],
      court_surface: ["hard", "clay", "grass", "carpet", "synthetic"],
      court_type: ["indoor", "outdoor", "covered"],
      day_enum: [
        "monday",
        "tuesday",
        "wednesday",
        "thursday",
        "friday",
        "saturday",
        "sunday",
      ],
      day_of_week: [
        "monday",
        "tuesday",
        "wednesday",
        "thursday",
        "friday",
        "saturday",
        "sunday",
      ],
      delivery_channel_enum: ["email", "sms", "push"],
      delivery_status_enum: [
        "pending",
        "success",
        "failed",
        "skipped_preference",
        "skipped_missing_contact",
      ],
      distance_unit_enum: ["km", "mi"],
      entry_format: ["singles", "doubles", "mixed_doubles"],
      entry_tax_mode_enum: ["none", "included", "added"],
      facility_contact_type_enum: [
        "general",
        "reservation",
        "maintenance",
        "other",
      ],
      facility_report_reason_enum: [
        "wrong_address",
        "incorrect_hours",
        "wrong_court_count",
        "wrong_surface_types",
        "outdated_contact_info",
        "wrong_amenities",
        "booking_rules",
        "permanently_closed",
        "other",
      ],
      facility_type_enum: [
        "park",
        "club",
        "indoor_center",
        "private",
        "other",
        "community_club",
        "municipal",
        "university",
        "school",
        "community_center",
      ],
      fee_payer_enum: ["player_pays", "organizer_absorbs"],
      file_type_enum: ["image", "video", "document", "audio", "other"],
      final_set_tiebreak: ["none", "standard_7pt", "super_tb_10pt"],
      gender_enum: ["male", "female", "other"],
      invite_source_enum: [
        "manual",
        "auto_match",
        "invite_list",
        "mailing_list",
        "growth_prompt",
      ],
      invite_status_enum: [
        "pending",
        "sent",
        "accepted",
        "expired",
        "bounced",
        "cancelled",
      ],
      league_member_status: ["active", "pending", "suspended", "inactive"],
      league_role: ["organizer", "co_organizer", "member"],
      league_status: ["active", "paused", "closed"],
      locale_enum: ["en-US", "en-CA", "fr-CA", "fr-FR"],
      location_type_enum: ["facility", "custom", "tbd"],
      lt_payment_status_enum: [
        "pending",
        "succeeded",
        "refunded",
        "partially_refunded",
        "failed",
        "cancelled",
      ],
      market_status_enum: ["waitlist", "beta", "live"],
      match_duration_enum: ["30", "60", "90", "120", "custom"],
      match_format: [
        "one_set",
        "two_of_three",
        "three_of_five",
        "pickleball_to_11",
        "pickleball_to_15",
        "pickleball_to_21",
      ],
      match_format_enum: ["singles", "doubles"],
      match_join_mode_enum: ["direct", "request"],
      match_outcome_enum: ["played", "mutual_cancel", "opponent_no_show"],
      match_participant_status_enum: [
        "pending",
        "requested",
        "joined",
        "declined",
        "left",
        "kicked",
        "waitlisted",
        "refused",
        "cancelled",
      ],
      match_report_priority_enum: ["high", "medium", "low"],
      match_report_reason_enum: [
        "harassment",
        "unsportsmanlike",
        "safety",
        "misrepresented_level",
        "inappropriate",
      ],
      match_report_status_enum: [
        "pending",
        "reviewed",
        "dismissed",
        "action_taken",
      ],
      match_type_enum: ["casual", "competitive", "both"],
      match_visibility_enum: ["public", "private"],
      member_role: ["owner", "admin", "manager", "staff", "member"],
      member_status: ["active", "inactive", "pending", "suspended"],
      message_status: ["sent", "delivered", "read", "failed"],
      network_member_request_type: [
        "direct_add",
        "join_request",
        "member_referral",
        "invite_code",
      ],
      network_member_role_enum: ["member", "moderator"],
      network_member_status: ["active", "pending", "blocked", "removed"],
      network_visibility: ["public", "private", "friends", "club"],
      notification_priority_enum: ["low", "normal", "high", "urgent"],
      notification_status: ["unread", "read", "archived"],
      notification_type: [
        "match_request",
        "match_confirmation",
        "match_cancellation",
        "message",
        "friend_request",
        "system",
      ],
      notification_type_enum: [
        "match_invitation",
        "reminder",
        "payment",
        "support",
        "chat",
        "system",
        "match_join_request",
        "match_join_accepted",
        "match_join_rejected",
        "match_player_joined",
        "match_cancelled",
        "match_updated",
        "match_starting_soon",
        "match_completed",
        "player_kicked",
        "player_left",
        "new_message",
        "friend_request",
        "rating_verified",
        "feedback_request",
        "score_confirmation",
        "feedback_reminder",
        "booking_created",
        "booking_cancelled_by_player",
        "booking_modified",
        "new_member_joined",
        "member_left",
        "member_role_changed",
        "payment_received",
        "payment_failed",
        "refund_processed",
        "daily_summary",
        "weekly_report",
        "booking_confirmed",
        "booking_reminder",
        "booking_cancelled_by_org",
        "membership_approved",
        "org_announcement",
        "match_new_available",
        "program_registration_confirmed",
        "program_registration_cancelled",
        "program_session_reminder",
        "program_session_cancelled",
        "program_waitlist_promoted",
        "program_payment_due",
        "program_payment_received",
        "match_check_in_available",
        "match_spot_opened",
        "community_join_request",
        "community_join_accepted",
        "community_join_rejected",
        "network_deleted",
        "reference_request_received",
        "reference_request_accepted",
        "reference_request_declined",
        "nearby_match_available",
        "morning_digest",
        "payouts_setup_required",
        "payouts_released",
        "payouts_expired_refunded",
        "reimbursement_received",
        "reimbursement_all_received",
        "availability_refresh_reminder",
        "match_time_suggested",
        "match_time_suggestion_accepted",
        "match_time_suggestion_declined",
        "admin_broadcast",
        "tournament_partner_registered",
        "tournament_partner_withdrew",
        "tournament_registration_received",
        "tournament_registration_approved",
        "tournament_registration_removed",
        "tournament_bracket_published",
        "tournament_match_completed",
        "tournament_updated",
        "tournament_cancelled",
        "tournament_completed",
        "session_published",
        "season_closed",
        "tournament_invitation",
        "league_invitation",
        "league_member_request",
        "league_member_approved",
        "session_confirm_reminder",
        "tournament_match_ready",
        "session_cancelled",
        "season_cancelled",
        "court_booking_nudge",
        "match_last_minute_spots",
        "match_unfilled_recovery",
        "play_rhythm_nudge",
        "tournament_registration_open",
        "league_member_rejected",
        "tournament_deadline_changed",
        "tournament_round_deadline_soon",
        "tournament_deadline_extended",
        "tournament_match_walkover",
        "tournament_dispute_escalated",
        "tournament_pool_eliminated",
        "tournament_action_required",
        "tournament_registration_closing_soon",
        "recurring_court_opened",
        "tournament_match_cancelled",
        "reference_request_dismissed",
        "account_suspended",
        "session_score_contested",
        "season_member_removed",
      ],
      odd_cardinality_mode: ["bye", "three_player", "drill"],
      opponent_level_assessment_enum: ["below", "at", "above"],
      organization_nature_enum: ["public", "private"],
      organization_type: [
        "club",
        "facility",
        "league",
        "academy",
        "association",
      ],
      organization_type_enum: ["club", "municipality", "city", "association"],
      pairing_mode: [
        "random",
        "by_rank",
        "avoid_repeat",
        "swiss",
        "balanced_doubles",
        "manual",
      ],
      pairing_team: ["a", "b"],
      payment_method: [
        "credit_card",
        "debit_card",
        "paypal",
        "cash",
        "bank_transfer",
      ],
      payment_plan_enum: ["full", "installment"],
      payment_status: ["pending", "completed", "failed", "refunded"],
      payout_timing_enum: ["hold_until_event_end", "pay_as_you_go"],
      play_attribute_enum: [
        "serve_speed_and_placement",
        "net_play",
        "court_coverage",
        "forehand_power",
        "shot_selection",
        "spin_control",
      ],
      play_style_enum: [
        "counterpuncher",
        "aggressive_baseliner",
        "serve_and_volley",
        "all_court",
      ],
      playing_hand: ["left", "right", "both"],
      playing_hand_enum: ["right", "left", "both"],
      program_status_enum: ["draft", "published", "cancelled", "completed"],
      program_type_enum: ["program", "lesson"],
      proof_auto_flag_status_enum: [
        "pending",
        "plausible",
        "implausible",
        "skipped",
        "error",
      ],
      proof_report_reason_enum: [
        "fake_proof",
        "misleading",
        "outdated",
        "stolen_content",
        "other",
      ],
      proof_status_enum: ["pending", "approved", "rejected"],
      proof_type_enum: ["external_link", "file"],
      rating_certification_method_enum: [
        "admin",
        "external_rating",
        "proof",
        "referrals",
      ],
      rating_request_status_enum: [
        "pending",
        "completed",
        "declined",
        "expired",
        "cancelled",
        "dismissed",
      ],
      rating_source_type: [
        "self_reported",
        "api_verified",
        "peer_verified",
        "admin_verified",
        "reference_verified",
      ],
      rating_system_code_enum: [
        "ntrp",
        "utr",
        "self_tennis",
        "dupr",
        "self_pickle",
      ],
      refund_policy_kind_enum: ["full", "partial", "none"],
      registration_payment_status_enum: [
        "pending",
        "succeeded",
        "failed",
        "refunded",
        "cancelled",
      ],
      registration_status: [
        "registered",
        "pending",
        "waitlisted",
        "withdrawn",
        "disqualified",
        "payment_pending",
      ],
      registration_status_enum: [
        "pending",
        "confirmed",
        "cancelled",
        "refunded",
      ],
      report_reason: [
        "inappropriate_behavior",
        "harassment",
        "spam",
        "cheating",
        "other",
      ],
      report_status: ["pending", "under_review", "resolved", "dismissed"],
      report_status_enum: [
        "pending",
        "under_review",
        "dismissed",
        "action_taken",
        "escalated",
      ],
      report_type_enum: [
        "harassment",
        "cheating",
        "inappropriate_content",
        "spam",
        "impersonation",
        "no_show",
        "unsportsmanlike",
        "safety",
        "misrepresented_level",
        "other",
      ],
      reputation_event_type: [
        "match_completed",
        "match_no_show",
        "match_ghosted",
        "match_on_time",
        "match_late",
        "match_cancelled_early",
        "match_cancelled_late",
        "match_repeat_opponent",
        "review_received_5star",
        "review_received_4star",
        "review_received_3star",
        "review_received_2star",
        "review_received_1star",
        "report_received",
        "report_dismissed",
        "report_upheld",
        "warning_issued",
        "suspension_lifted",
        "peer_rating_given",
        "first_match_bonus",
        "feedback_submitted",
        "match_left_late",
        "tournament_unresponsive",
      ],
      reputation_tier: ["unknown", "bronze", "silver", "gold", "platinum"],
      role_enum: ["admin", "staff", "player", "coach", "owner"],
      score_validation_status: ["pending_validation", "validated", "rejected"],
      season_member_status: [
        "pending",
        "enrolled",
        "withdrawn",
        "payment_pending",
        "disqualified",
      ],
      season_status: ["draft", "open", "closed", "cancelled"],
      session_match_status: [
        "pending",
        "in_progress",
        "completed",
        "retired",
        "walkover",
        "disputed",
        "cancelled",
      ],
      session_presence_status: [
        "confirmed",
        "declined",
        "pending",
        "waitlisted",
      ],
      session_status: [
        "draft",
        "published",
        "in_progress",
        "completed",
        "cancelled",
      ],
      share_channel_enum: [
        "sms",
        "email",
        "whatsapp",
        "share_sheet",
        "copy_link",
      ],
      share_status_enum: [
        "pending",
        "sent",
        "viewed",
        "accepted",
        "expired",
        "cancelled",
      ],
      skill_level: ["beginner", "intermediate", "advanced", "professional"],
      storage_provider_enum: ["supabase", "backblaze"],
      surface_type_enum: [
        "hard",
        "clay",
        "grass",
        "synthetic",
        "carpet",
        "concrete",
        "asphalt",
      ],
      time_period: ["morning", "afternoon", "evening", "night"],
      tournament_match_status: [
        "pending",
        "in_progress",
        "completed",
        "retired",
        "walkover",
        "disputed",
        "cancelled",
      ],
      tournament_registration_mode: ["open", "invite_only", "approval"],
      tournament_status: [
        "draft",
        "registration_open",
        "registration_closed",
        "in_progress",
        "completed",
        "cancelled",
        "archived",
      ],
      tournament_visibility: ["public", "private", "community"],
      user_role: ["player", "admin", "super_admin"],
    },
  },
} as const
