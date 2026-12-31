# Wrapper around the Planning Center API which adds helpful extra functionality

require "pco_api"
require "common"
require_relative "section"
require 'active_support/time'
require 'active_support/core_ext/object/blank'

module PCO
    extend self

    def pco_api
        @pco_api ||= PCO::API.new(basic_auth_token: credential("PCO_API_KEY"), basic_auth_secret: credential("PCO_API_SECRET"))
    end

    def credential(name)
        value = ENV[name].to_s
        raise "#{name} isn't set: run it under `secrets` (an unattended job reads Planning Center API from the Launch vault)" if value.empty?

        value
    end

    # Get the service type by name
    def find_service_type_by_name(name)
        pco_api.services.v2.service_types.get["data"].each do |service_type|
            if service_type["attributes"]["name"] == name
                return service_type
            end
        end
        raise "Service type not found: #{name}"
    end

    # Find the latest plan for a service type
    def get_plan(service_type_id, page = 1, last = nil, res = [])
        warn "Getting plan page #{page}..."
        today = Date.today
        plans = pco_api.services.v2.service_types[service_type_id].plans.get(order: "-sort_date", per_page: 50, offset: (page - 1) * 50)["data"]
        plans.each do |plan|
            time_raw = plan["attributes"]["sort_date"]
            time = Time.parse(time_raw).to_i
            if time < (today).to_time.to_i
                return res
            end
            res.unshift(plan)
            last = plan
        end
        get_plan(service_type_id, page + 1, last, res)
    end

    # Get the title and author of a song
    def get_song_info(id, arrangement_id)
        song = pco_api.services.v2.songs[id].get["data"]
        arrangement = pco_api.services.v2.songs[song["id"]].arrangements[arrangement_id].get["data"]
        arrangement_name = arrangement["attributes"]["name"]
        arrangement_name = arrangement_name.split(" - ").first
        author = arrangement_name.gsub("Arrangement", "").strip
        if author == "Default" && !song["attributes"]["author"].nil?
            author = song["attributes"]["author"].split(",").first.gsub(/[bB]y/, "").strip
        end
        author = special_case_author(song["attributes"]["title"]) || author
        title_raw = song["attributes"]["title"].strip
        title = special_case_name(title_raw) || title_raw
        {
            title: title.gsub("'", ""),
            author: author
        }
    end

    # Items of a plan in order, with start offsets, song arrangements, keys and notes
    def plan_run_sheet(service_type_id, plan_id)
        plan = pco_api.services.v2.service_types[service_type_id].plans[plan_id]
        attrs = plan.get["data"]["attributes"]
        res = plan.items.get(per_page: 100, include: "song,arrangement,key,item_notes")
        included = (res["included"] || []).to_h { |inc| [[inc["type"], inc["id"]], inc["attributes"]] }
        offset = -res["data"].sum { |item| item["attributes"]["service_position"] == "pre" ? item["attributes"]["length"].to_i : 0 }
        items = res["data"].sort_by { |item| item["attributes"]["sequence"] }.map do |item|
            entry = run_sheet_item(item, included, offset)
            offset += entry[:length]
            entry
        end
        {
            id: plan_id.to_s,
            service_type_id: service_type_id.to_s,
            title: attrs["title"],
            series_title: attrs["series_title"],
            dates: attrs["dates"],
            sort_date: attrs["sort_date"],
            total_length: attrs["total_length"],
            items: items
        }
    end

    def plan?(service_type_id, plan_id)
        pco_api.services.v2.service_types[service_type_id].plans[plan_id].get
        true
    rescue PCO::API::Errors::NotFound
        false
    end

    def plan_copy(service_type_id, plan_id)
        plan = pco_api.services.v2.service_types[service_type_id].plans[plan_id]
        attrs = plan.get["data"]["attributes"]
        items, included = every_page(plan.items, include: "arrangement,item_notes")
        times, = every_page(plan.plan_times)
        notes, = every_page(plan.notes)
        people, teams = every_page(plan.team_members, include: "team")
        { "items_count" => items, "plan_notes_count" => notes, "plan_people_count" => people }.each do |count, found|
            raise "#{count} is #{attrs[count]} but none came back" if found.empty? && attrs[count].to_i > 0
        end
        teams = teams.to_h { |team| [team["id"], team["attributes"]["name"]] }
        {
            plan_id: plan_id.to_s,
            service_type_id: service_type_id.to_s,
            title: attrs["title"],
            service_at: times.select { |time| time["attributes"]["time_type"] == "service" }.map { |time| time["attributes"]["starts_at"] }.min,
            times: times.map { |time| copied_time(time) },
            items: items.sort_by { |item| item["attributes"]["sequence"] }.map { |item| copied_item(item, included) },
            notes: notes.map { |note| { id: note["id"], category: note["attributes"]["category_name"], content: note["attributes"]["content"] } },
            people: people.map { |person| copied_person(person, teams) }
        }
    end

    IN_SCOPE = ["Sunday AM Service", "Sunday PM Service", "Wednesday Service", "Special Events"]

    def upcoming(from, to, names = IN_SCOPE)
        types = pco_api.services.v2.service_types.get(per_page: 100)["data"].select { |type| names.include?(type["attributes"]["name"]) }
        types.flat_map { |type| upcoming_plans(type, from, to) }.sort_by { |plan| plan[:service_at] }
    end

    # Execute methods on items in a plan
    def act_on_items(plan, song, header, generic)
        info "Getting items for plan #{plan['attributes']['sort_date']}..."
        items = pco_api.services.v2.service_types[plan["relationships"]["service_type"]["data"]["id"]].plans[plan["id"]].items.get(per_page: 50)["data"]
        items.each do |item|
            position = item["attributes"]["service_position"]
            next unless position == "during"
            type = item["attributes"]["item_type"]
            case type
            when "song"
                song.(item)
            when "header"
                header.(item)
            when "item"
                generic.(item)
            else
                raise "Unknown item type: #{type}"
            end
        end
    end

    private

    def every_page(endpoint, **params)
        data, included = [], []
        loop do
            res = endpoint.get(per_page: 100, offset: data.size, **params)
            data += res["data"]
            included += res["included"].to_a
            return [data, included] if data.size >= res["meta"]["total_count"]
            raise "Only #{data.size} of #{res["meta"]["total_count"]} came back" if res["data"].empty?
        end
    end

    def copied_time(time)
        attrs = time["attributes"]
        { id: time["id"], type: attrs["time_type"], name: attrs["name"], starts_at: attrs["starts_at"], ends_at: attrs["ends_at"] }
    end

    def copied_item(item, included)
        attrs = item["attributes"]
        find = ->(ref) { included.find { |inc| inc.values_at("type", "id") == ref.values_at("type", "id") }&.fetch("attributes") if ref }
        arrangement = find.(item.dig("relationships", "arrangement", "data"))
        notes = item.dig("relationships", "item_notes", "data").to_a.filter_map(&find).map { |note| "#{note["category_name"]}: #{note["content"]}" }
        sequence = attrs["custom_arrangement_sequence_full"] || arrangement&.dig("sequence_full")
        {
            id: item["id"],
            title: attrs["title"].to_s.strip,
            item_type: attrs["item_type"],
            song_id: item.dig("relationships", "song", "data", "id"),
            key_name: attrs["key_name"].presence,
            arrangement: arrangement&.dig("name"),
            sequence: sequence.presence && sequence.map { |part| part.values_at("label", "number").join(" ").strip }.join(", "),
            notes: [attrs["description"].presence, *notes].compact
        }
    end

    def copied_person(person, teams)
        attrs = person["attributes"]
        { id: person["id"], name: attrs["name"], team: teams[person.dig("relationships", "team", "data", "id")],
          position: attrs["team_position_name"], status: attrs["status"] }
    end

    def upcoming_plans(type, from, to)
        res = pco_api.services.v2.service_types[type["id"]].plans.get(filter: "after,before", after: from.to_date.iso8601,
            before: (to.to_date + 1).iso8601, order: "sort_date", per_page: 100, include: "plan_times")
        times = (res["included"] || []).to_h { |inc| [inc["id"], inc["attributes"]] }
        res["data"].filter_map do |plan|
            attrs = plan["attributes"]
            plan_times = plan.dig("relationships", "plan_times", "data").to_a.filter_map { |ref| times[ref["id"]] }.group_by { |time| time["time_type"] }
            services = plan_times.fetch("service", [])
            service_at = services.map { |time| starts_at(time) }.min
            if service_at.nil?
                warning "#{type["attributes"]["name"]} plan #{plan["id"]} (#{attrs["sort_date"]}) has no service time"
                next
            end
            next unless service_at.between?(from, to)
            {
                plan_id: plan["id"],
                service_type_id: type["id"],
                service_type: type["attributes"]["name"],
                date: attrs["sort_date"][0, 10],
                service_at: service_at.utc.iso8601,
                rehearsal_at: rehearsal_at(plan_times.fetch("rehearsal", []), service_at)&.utc&.iso8601,
                ends_at: ends_at(services, service_at, attrs["total_length"]).utc.iso8601,
                title: attrs["title"],
                series_title: attrs["series_title"]
            }
        end
    end

    def starts_at(time) = Time.parse(time["starts_at"])

    def same_day?(time, other) = time.getlocal.to_date == other.getlocal.to_date

    def rehearsal_at(rehearsals, service_at)
        rehearsals.map { |time| starts_at(time) }.select { |at| at < service_at && same_day?(at, service_at) }.min
    end

    def ends_at(services, service_at, length)
        services.select { |time| same_day?(starts_at(time), service_at) }
            .map { |time| time["ends_at"] ? Time.parse(time["ends_at"]) : starts_at(time) + length.to_i }.max
    end

    def run_sheet_item(item, included, offset)
        attrs = item["attributes"]
        rel = item["relationships"]
        notes = (rel.dig("item_notes", "data") || []).filter_map { |ref| included[["ItemNote", ref["id"]]] }
        entry = {
            id: item["id"],
            title: attrs["title"].to_s.strip,
            item_type: attrs["item_type"],
            service_position: attrs["service_position"],
            length: attrs["length"].to_i,
            start_offset: offset,
            key_name: attrs["key_name"],
            description: attrs["description"],
            notes: notes.map { |note| { category: note["category_name"], content: note["content"] } }
        }
        return entry unless attrs["item_type"] == "song"
        entry.merge(run_sheet_song(rel, included))
    end

    def run_sheet_song(rel, included)
        song_id = rel.dig("song", "data", "id")
        arrangement_id = rel.dig("arrangement", "data", "id")
        song = included[["Song", song_id]] || {}
        arrangement = included[["Arrangement", arrangement_id]]
        key = included[["Key", rel.dig("key", "data", "id")]]
        res = {
            song_id: song_id,
            ccli_number: song["ccli_number"],
            arrangement_id: arrangement_id,
            arrangement_name: arrangement&.dig("name"),
            sequence: (arrangement&.dig("sequence_full") || []).map { |part| part.values_at("label", "number").join(" ").strip },
            key: key && key.slice("name", "starting_key", "ending_key").transform_keys(&:to_sym),
            arrangement_keys: []
        }
        if arrangement.nil?
            warning " - No arrangement for song #{song_id}"
            return res
        end
        begin
            res.merge!(get_song_info(song_id, arrangement_id))
            res[:arrangement_keys] = pco_api.services.v2.songs[song_id].arrangements[arrangement_id].keys.get["data"].map { |k| k["attributes"]["starting_key"] }
        rescue => e
            warning " - Could not get arrangement #{arrangement_id} for song #{song_id}: #{e.message}"
        end
        res
    end

    def special_case_author(name)
        return case name.downcase
        when "gratitude"
            "Brandon Lake"
        when "give me jesus (wilson)"
            "James Wilson"
        when "see a victory"
            "Elevation Worship"
        else
            nil
        end
    end

    def special_case_name(name)
        return case name.downcase
        when "give me jesus (wilson)"
            "Give Me Jesus"
        else
            nil
        end
    end
end
