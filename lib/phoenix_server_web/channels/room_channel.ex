defmodule PhoenixServerWeb.RoomChannel do
  use Phoenix.Channel
  alias PhoenixServer.OrderStore
  alias PhoenixServer.ReportStore
  alias PhoenixServer.RemoteAccountabilityStore
  alias PhoenixServer.TaskFlowStore
  alias PhoenixServer.UnitDirectory
  alias PhoenixServer.MedevacSupervisor

  @allowed_channels ["ROMEO", "LIMA", "CHARLIE", "DELTA", "TANGO", "DM"]
  @leadership_channels ["LIMA", "CHARLIE"]
  @dissemination_channel "DELTA"

  def join("rooms:" <> raw_topic, %{"user" => user_id, "rank" => rank, "mos" => mos} = payload, socket) do
    case parse_topic(raw_topic) do
      {:ok, _topic_unit, channel} ->
        user_unit = normalize_unit(Map.get(payload, "unit", "DEFAULT"))
        user_id = String.trim(to_string(user_id))
        user_rank = String.trim(to_string(rank)) |> String.upcase()
        user_mos = String.trim(to_string(mos)) |> String.upcase()

        UnitDirectory.register_user(user_unit, user_id, user_rank, user_mos)

        send(self(), :after_join)

        {:ok,
         socket
         |> assign(:topic, channel)
         |> assign(:unit, user_unit)
         |> assign(:user_id, user_id)
         |> assign(:rank, user_rank)
         |> assign(:mos, user_mos)}

      :error ->
        {:error, %{reason: "invalid_channel_topic"}}
    end
  end

  def join("rooms:" <> _topic, _payload, _socket), do: {:error, %{reason: "missing_login_profile"}}

  def handle_info(:after_join, socket) do
    if socket.assigns.topic == @dissemination_channel do
      Enum.each(OrderStore.list_orders(socket.assigns.unit), fn order_payload ->
        push(socket, "incoming", order_payload)
      end)
    end

    if socket.assigns.topic == "TANGO" do
      Enum.each(TaskFlowStore.list_tasks(socket.assigns.unit), fn task_payload ->
        push(socket, "incoming", task_payload)
      end)
    end

    if socket.assigns.topic in ["LIMA", "CHARLIE"] do
      Enum.each(ReportStore.list_reports(socket.assigns.topic, socket.assigns.unit), fn report_payload ->
        push(socket, "incoming", report_payload)
      end)
    end

    if socket.assigns.topic == "CHARLIE" do
      push(socket, "unit_directory", %{
        units: UnitDirectory.list_units(exclude_unit: socket.assigns.unit),
        query: ""
      })
    end

    # Send welcome message or history here
    push(socket, "welcome", %{text: "[ SYSTEM ] Welcome to #{socket.assigns.topic}", user: "SYSTEM"})

    # Broadcast join event
    broadcast(socket, "presence", %{type: "system", text: "[ #{socket.assigns.user_id} JOINED #{socket.assigns.topic} ]", user: "SYSTEM"})
    {:noreply, socket}
  end

  def handle_info({"event", payload}, socket) when is_map(payload) do
    push(socket, "incoming", payload)
    {:noreply, socket}
  end

  def handle_in("message", payload, socket) do
    text = Map.get(payload, "text", "")
    clean_text = String.trim(text)

    if clean_text == "" do
      {:noreply, socket}
    else
      maybe_target_unit =
        payload
        |> Map.get("target_unit", "")
        |> normalize_unit()

      maybe_target_individual =
        payload
        |> Map.get("target_individual", "")
        |> to_string()
        |> String.trim()

      sender_unit = normalize_unit(socket.assigns.unit)

      if socket.assigns.topic == "CHARLIE" do
        cond do
          maybe_target_unit == "" ->
            push(socket, "incoming", %{
              type: "system",
              channel: "CHARLIE",
              user: "SYSTEM",
              text: "[CHARLIE COMMS] Provide a target unit for cross-unit coordination.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })

          maybe_target_unit == sender_unit ->
            push(socket, "incoming", %{
              type: "system",
              channel: "CHARLIE",
              user: "SYSTEM",
              text: "[CHARLIE COMMS] Target unit must be different from your unit.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })

          not UnitDirectory.unit_exists?(maybe_target_unit) ->
            push(socket, "incoming", %{
              type: "system",
              channel: "CHARLIE",
              user: "SYSTEM",
              text: "[CHARLIE COMMS] Target unit not found in unit directory.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })

          true ->
            comm_instance_id = build_charlie_instance_id(sender_unit, maybe_target_unit)

            msg_payload = %{
              type: "message",
              channel: socket.assigns.topic,
              user: socket.assigns.user_id,
              unit: sender_unit,
              source_unit: sender_unit,
              target_unit: maybe_target_unit,
              comm_instance_id: comm_instance_id,
              comm_participants: Enum.sort([sender_unit, maybe_target_unit]),
              text: clean_text,
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            }

            broadcast!(socket, "incoming", msg_payload)
        end
      else
        if socket.assigns.topic == "DM" and maybe_target_individual == "" do
          push(socket, "incoming", %{
            type: "system",
            channel: "DM",
            user: "SYSTEM",
            text: "[DM] Provide a target individual before sending.",
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          })
        else
          msg_payload = %{
            type: "message",
            channel: socket.assigns.topic,
            user: socket.assigns.user_id,
            unit: sender_unit,
            text: clean_text,
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          }
          |> maybe_put_target_individual(socket.assigns.topic, maybe_target_individual)

          broadcast!(socket, "incoming", msg_payload)
        end
      end

      if socket.assigns.topic == "TANGO" and Regex.match?(~r/^\/(end task|complete task)$/i, clean_text) do
        complete_latest_task_from_chat(socket)
      else
        if socket.assigns.topic == "TANGO" and Regex.match?(~r/^(end task|complete task)$/i, clean_text) do
          push(socket, "incoming", %{
            type: "system",
            channel: "TANGO",
            user: "SYSTEM",
            text: "[TASK FLOW] Use /complete task or /end task to trigger command completion.",
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          })
        end
      end

      {:noreply, socket}
    end
  end

  def handle_in("search_units", payload, socket) do
    if socket.assigns.topic == "CHARLIE" do
      query =
        payload
        |> Map.get("query", "")
        |> to_string()
        |> String.trim()

      push(socket, "unit_directory", %{
        units: UnitDirectory.list_units(query: query, exclude_unit: socket.assigns.unit),
        query: query
      })
    end

    {:noreply, socket}
  end

  def handle_in(
        "disseminate_order",
      %{"goal" => goal, "who" => who, "when" => order_when, "where" => order_where, "uniform" => uniform},
        socket
      ) do
    if socket.assigns.topic in @leadership_channels and chat_leader?(socket.assigns.rank) do
      order_id = OrderStore.next_order_id()

      payload = %{
        type: "order",
        operation: "general_order",
        order_id: order_id,
        user: socket.assigns.user_id,
        unit: socket.assigns.unit,
        channel: @dissemination_channel,
        source_channel: socket.assigns.topic,
        goal: String.trim(goal),
        who: String.trim(who),
        when: String.trim(order_when),
        where: String.trim(order_where),
        uniform: String.trim(uniform),
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      }

      OrderStore.add_order(payload, socket.assigns.unit)
      PhoenixServerWeb.Endpoint.broadcast!(topic_for(socket.assigns.unit, @dissemination_channel), "incoming", payload)
      create_and_broadcast_task(payload, socket.assigns.unit)

      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[DISSEMINATED] #{order_id} sent to #{@dissemination_channel}. Task thread opened in TANGO.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    else
      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[AUTH] Only chat leaders can disseminate from leadership chat.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    end

    {:noreply, socket}
  end

  def handle_in("report_sitrep", %{"summary" => summary} = payload, socket) do
    if socket.assigns.topic == "ROMEO" do
      clean_summary = String.trim(summary)
      _requested_destinations = report_destinations(payload)
      destinations = ["LIMA", "CHARLIE"]

      if clean_summary == "" do
        push(socket, "incoming", %{
          type: "system",
          channel: "ROMEO",
          user: "SYSTEM",
          text: "[SITREP] Summary is required.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      else
        report_number = ReportStore.next_report_number("SITREP")

        broadcast_romeo_report(socket, "SITREP", Integer.to_string(report_number), clean_summary, destinations)
        push_romeo_report_sent(socket, "SITREP", Integer.to_string(report_number), destinations)

        push(socket, "incoming", %{
          type: "system",
          channel: "ROMEO",
          user: "SYSTEM",
          text: "[SITREP SENT] ##{report_number} delivered to #{format_report_destinations(destinations)}.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      end
    else
      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[AUTH] SITREP can only be reported from ROMEO.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    end

    {:noreply, socket}
  end

  def handle_in("report_lace", %{"summary" => summary} = payload, socket) do
    if socket.assigns.topic == "ROMEO" do
      clean_summary = String.trim(summary)
      _requested_destinations = report_destinations(payload)
      destinations = ["LIMA", "CHARLIE"]

      if clean_summary == "" do
        push(socket, "incoming", %{
          type: "system",
          channel: "ROMEO",
          user: "SYSTEM",
          text: "[LACE] Summary is required.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      else
        report_number = ReportStore.next_report_number("LACE")

        broadcast_romeo_report(socket, "LACE", Integer.to_string(report_number), clean_summary, destinations)
        push_romeo_report_sent(socket, "LACE", Integer.to_string(report_number), destinations)

        push(socket, "incoming", %{
          type: "system",
          channel: "ROMEO",
          user: "SYSTEM",
          text: "[LACE SENT] ##{report_number} delivered to #{format_report_destinations(destinations)}.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      end
    else
      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[AUTH] LACE can only be reported from ROMEO.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    end

    {:noreply, socket}
  end

  def handle_in("report_sbar", %{"summary" => summary} = payload, socket) do
    if socket.assigns.topic == "ROMEO" do
      clean_summary = String.trim(summary)
      _requested_destinations = report_destinations(payload)
      destinations = ["LIMA", "CHARLIE"]

      if clean_summary == "" do
        push(socket, "incoming", %{
          type: "system",
          channel: "ROMEO",
          user: "SYSTEM",
          text: "[SBAR] Summary is required.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      else
        report_number = ReportStore.next_report_number("SBAR")

        broadcast_romeo_report(socket, "SBAR", Integer.to_string(report_number), clean_summary, destinations)
        push_romeo_report_sent(socket, "SBAR", Integer.to_string(report_number), destinations)

        push(socket, "incoming", %{
          type: "system",
          channel: "ROMEO",
          user: "SYSTEM",
          text: "[SBAR SENT] ##{report_number} delivered to #{format_report_destinations(destinations)}.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      end
    else
      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[AUTH] SBAR can only be reported from ROMEO.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    end

    {:noreply, socket}
  end

  def handle_in("report_medevac", %{"summary" => summary} = payload, socket) do
    if socket.assigns.topic == "ROMEO" do
      clean_summary = String.trim(summary)
      _requested_destinations = report_destinations(payload)
      destinations = ["LIMA", "CHARLIE"]

      if clean_summary == "" do
        push(socket, "incoming", %{
          type: "system",
          channel: "ROMEO",
          user: "SYSTEM",
          text: "[MEDEVAC] Summary is required.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      else
        {:ok, medevac_id} = MedevacSupervisor.request_medevac(socket.assigns.unit, socket.assigns.user_id, clean_summary)

        broadcast_romeo_report(socket, "MEDEVAC", medevac_id, clean_summary, destinations)
        push_romeo_report_sent(socket, "MEDEVAC", medevac_id, destinations)

        push(socket, "incoming", %{
          type: "system",
          channel: "ROMEO",
          user: "SYSTEM",
          text: "[MEDEVAC REQUEST SENT] #{medevac_id} delivered to #{format_report_destinations(destinations)}.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      end
    else
      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[AUTH] MEDEVAC can only be reported from ROMEO.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    end

    {:noreply, socket}
  end

  def handle_in(
        "disseminate_remote_accountability",
        %{"goal" => goal, "who" => who, "when" => order_when} = payload,
        socket
      ) do
    if socket.assigns.topic in @leadership_channels and chat_leader?(socket.assigns.rank) do
      order_id = OrderStore.next_order_id()
      order_where = payload |> Map.get("where", "") |> to_string()
      uniform = payload |> Map.get("uniform", "") |> to_string()

      payload = %{
        type: "order",
        operation: "remote_accountability",
        order_id: order_id,
        user: socket.assigns.user_id,
        unit: socket.assigns.unit,
        channel: @dissemination_channel,
        source_channel: socket.assigns.topic,
        goal: String.trim(goal),
        who: String.trim(who),
        when: String.trim(order_when),
        where: String.trim(order_where),
        uniform: String.trim(uniform),
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      }

      RemoteAccountabilityStore.register_session(%{
        order_id: order_id,
        source_channel: socket.assigns.topic,
        initiated_by: socket.assigns.user_id,
        goal: String.trim(goal),
        unit: socket.assigns.unit
      }, socket.assigns.unit)

      OrderStore.add_order(payload, socket.assigns.unit)
      PhoenixServerWeb.Endpoint.broadcast!(topic_for(socket.assigns.unit, @dissemination_channel), "incoming", payload)

      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[REMOTE ACCOUNTABILITY] #{order_id} sent to #{@dissemination_channel}. Awaiting subordinate ACKs in DELTA.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    else
      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[AUTH] Only chat leaders can disseminate remote accountability.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    end

    {:noreply, socket}
  end

  def handle_in("ack_order", %{"order_id" => order_id}, socket) do
    if socket.assigns.topic == @dissemination_channel do
      trimmed_order_id = String.trim(order_id)

      payload = %{
        type: "order_ack",
        channel: @dissemination_channel,
        user: socket.assigns.user_id,
        text: "✅ ACK #{trimmed_order_id}",
        order_id: trimmed_order_id,
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      }

      # Persist ACK on all dissemination orders so check marks survive channel re-entry.
      OrderStore.add_ack(trimmed_order_id, socket.assigns.user_id, socket.assigns.unit)

      case RemoteAccountabilityStore.ack(trimmed_order_id, socket.assigns.user_id, socket.assigns.unit) do
        {:ok, _session, true} ->
          broadcast!(socket, "incoming", payload)

        {:ok, _session, false} ->
          push(socket, "incoming", %{
            type: "system",
            channel: @dissemination_channel,
            user: "SYSTEM",
            text: "[REMOTE ACCOUNTABILITY] ✅ already recorded for #{trimmed_order_id}.",
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          })

        {:error, :not_found} ->
          broadcast!(socket, "incoming", payload)
      end
    end

    {:noreply, socket}
  end

  def handle_in("end_remote_accountability", %{"order_id" => order_id}, socket) do
    if (socket.assigns.topic in @leadership_channels or socket.assigns.topic == @dissemination_channel) and
         chat_leader?(socket.assigns.rank) do
      trimmed_order_id = String.trim(order_id)

      case RemoteAccountabilityStore.end_session(trimmed_order_id, socket.assigns.user_id, socket.assigns.unit) do
        {:ok, session} ->
          report_payload = %{
            type: "remote_accountability_report",
            channel: "LIMA",
            order_id: trimmed_order_id,
            report_id: "RAR:" <> trimmed_order_id,
            user: "SYSTEM",
            text: build_remote_accountability_report(session),
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          }

          ReportStore.add_report(report_payload, socket.assigns.unit)
          PhoenixServerWeb.Endpoint.broadcast!(topic_for(socket.assigns.unit, "LIMA"), "incoming", report_payload)

          push(socket, "incoming", %{
            type: "system",
            channel: socket.assigns.topic,
            user: "SYSTEM",
            text: "[REMOTE ACCOUNTABILITY] #{trimmed_order_id} ended. Report sent to LIMA.",
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          })

        {:error, :already_ended, session} ->
          report_payload = %{
            type: "remote_accountability_report",
            channel: "LIMA",
            order_id: trimmed_order_id,
            report_id: "RAR:" <> trimmed_order_id,
            user: "SYSTEM",
            text: build_remote_accountability_report(session),
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          }

          ReportStore.add_report(report_payload, socket.assigns.unit)
          PhoenixServerWeb.Endpoint.broadcast!(topic_for(socket.assigns.unit, "LIMA"), "incoming", report_payload)

          push(socket, "incoming", %{
            type: "system",
            channel: socket.assigns.topic,
            user: "SYSTEM",
            text: "[REMOTE ACCOUNTABILITY] #{trimmed_order_id} is already ended. Report re-sent to LIMA.",
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          })

        {:error, :not_found} ->
          push(socket, "incoming", %{
            type: "system",
            channel: socket.assigns.topic,
            user: "SYSTEM",
            text: "[REMOTE ACCOUNTABILITY] #{trimmed_order_id} not found.",
            timestamp: DateTime.utc_now() |> DateTime.to_unix()
          })
      end
    else
      push(socket, "incoming", %{
        type: "system",
        channel: socket.assigns.topic,
        user: "SYSTEM",
        text: "[AUTH] Only leadership can end remote accountability.",
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      })
    end

    {:noreply, socket}
  end

  def handle_in("complete_task", %{"task_id" => task_id}, socket) do
    if socket.assigns.topic == "TANGO" do
      trimmed_task_id = String.trim(task_id)
      task = TaskFlowStore.get_task(trimmed_task_id, socket.assigns.unit)

      can_complete =
        chat_leader?(socket.assigns.rank) or
          (task && Map.get(task, :initiated_by) == socket.assigns.user_id)

      if can_complete do
        case TaskFlowStore.complete_task(trimmed_task_id, socket.assigns.user_id, socket.assigns.unit) do
          {:ok, task} ->
            broadcast!(socket, "incoming", %{
              type: "task_complete",
              task_id: task.task_id,
              completed_by: task.completed_by,
              completed_at: task.completed_at,
              status: task.status,
              text: "✅ TASK #{task.task_id} marked complete by #{task.completed_by}.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })

            report_payload = %{
              type: "task_completion_report",
              channel: task.source_channel,
              task_id: task.task_id,
              order_id: task.order_id,
              report_id: "TCR:" <> task.task_id,
              user: "SYSTEM",
              text: build_task_completion_report(task),
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            }

            ReportStore.add_report(report_payload, socket.assigns.unit)
            PhoenixServerWeb.Endpoint.broadcast!(topic_for(socket.assigns.unit, task.source_channel), "incoming", report_payload)

          {:error, :already_completed, task} ->
            push(socket, "incoming", %{
              type: "system",
              channel: "TANGO",
              user: "SYSTEM",
              text: "[TASK FLOW] #{task.task_id} is already complete.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })

          {:error, :not_found} ->
            push(socket, "incoming", %{
              type: "system",
              channel: "TANGO",
              user: "SYSTEM",
              text: "[TASK FLOW] Task #{trimmed_task_id} not found.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })
        end
      else
        push(socket, "incoming", %{
          type: "system",
          channel: "TANGO",
          user: "SYSTEM",
          text: "[AUTH] Only leaders or the task initiator can complete tasks.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
      end
    end

    {:noreply, socket}
  end

  def handle_in(_, _, socket), do: {:noreply, socket}

  defp complete_latest_task_from_chat(socket) do
    task = TaskFlowStore.latest_open_task("TANGO", socket.assigns.unit)

    cond do
      is_nil(task) ->
        push(socket, "incoming", %{
          type: "system",
          channel: "TANGO",
          user: "SYSTEM",
          text: "[TASK FLOW] No open tasks to complete.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })

      chat_leader?(socket.assigns.rank) or Map.get(task, :initiated_by) == socket.assigns.user_id ->
        case TaskFlowStore.complete_task(task.task_id, socket.assigns.user_id, socket.assigns.unit) do
          {:ok, completed_task} ->
            broadcast!(socket, "incoming", %{
              type: "task_complete",
              task_id: completed_task.task_id,
              completed_by: completed_task.completed_by,
              completed_at: completed_task.completed_at,
              status: completed_task.status,
              text: "✅ TASK #{completed_task.task_id} marked complete by #{completed_task.completed_by}.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })

            report_payload = %{
              type: "task_completion_report",
              channel: completed_task.source_channel,
              task_id: completed_task.task_id,
              order_id: completed_task.order_id,
              report_id: "TCR:" <> completed_task.task_id,
              user: "SYSTEM",
              text: build_task_completion_report(completed_task),
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            }

            ReportStore.add_report(report_payload, socket.assigns.unit)
            PhoenixServerWeb.Endpoint.broadcast!(topic_for(socket.assigns.unit, completed_task.source_channel), "incoming", report_payload)

          {:error, :already_completed, completed_task} ->
            push(socket, "incoming", %{
              type: "system",
              channel: "TANGO",
              user: "SYSTEM",
              text: "[TASK FLOW] #{completed_task.task_id} is already complete.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })

          {:error, :not_found} ->
            push(socket, "incoming", %{
              type: "system",
              channel: "TANGO",
              user: "SYSTEM",
              text: "[TASK FLOW] Task not found.",
              timestamp: DateTime.utc_now() |> DateTime.to_unix()
            })
        end

      true ->
        push(socket, "incoming", %{
          type: "system",
          channel: "TANGO",
          user: "SYSTEM",
          text: "[AUTH] Only leaders or the task initiator can complete tasks.",
          timestamp: DateTime.utc_now() |> DateTime.to_unix()
        })
    end
  end

  defp create_and_broadcast_task(order_payload, unit) do
    task_id = "TSK-" <> Map.get(order_payload, :order_id)

    task_payload = %{
      type: "task_order",
      task_id: task_id,
      order_id: Map.get(order_payload, :order_id),
      operation: Map.get(order_payload, :operation, "general_order"),
      source_channel: Map.get(order_payload, :source_channel, "LIMA"),
      user: Map.get(order_payload, :user, "SYSTEM"),
      unit: normalize_unit(unit),
      channel: "TANGO",
      goal: Map.get(order_payload, :goal, ""),
      who: Map.get(order_payload, :who, ""),
      when: Map.get(order_payload, :when, ""),
      where: Map.get(order_payload, :where, ""),
      uniform: Map.get(order_payload, :uniform, ""),
      status: "OPEN",
      timestamp: DateTime.utc_now() |> DateTime.to_unix()
    }

    TaskFlowStore.register_task(%{
      task_id: task_id,
      order_id: task_payload.order_id,
      source_channel: task_payload.source_channel,
      initiated_by: task_payload.user,
      goal: task_payload.goal,
      who: task_payload.who,
      when: task_payload.when,
      where: task_payload.where,
      uniform: task_payload.uniform,
      operation: task_payload.operation,
      status: "OPEN",
      channel: "TANGO",
      unit: normalize_unit(unit)
    }, unit)

    PhoenixServerWeb.Endpoint.broadcast!(topic_for(unit, "TANGO"), "incoming", task_payload)
  end

  defp chat_leader?(rank) do
    normalized_rank =
      rank
      |> to_string()
      |> String.trim()
      |> String.upcase()

    nco_ranks = ["CPL", "SGT", "SSG", "SFC", "MSG", "1SG", "SGM", "CSM"]
    officer_ranks = ["2LT", "1LT", "CPT", "MAJ", "LTC", "COL", "BG", "MG", "LTG", "GEN", "GA"]
    warrant_ranks = ["WO1", "CW2", "CW3", "CW4", "CW5"]

    normalized_rank in nco_ranks or
      normalized_rank in officer_ranks or
      normalized_rank in warrant_ranks or
      Regex.match?(~r/^O([1-9]|10)$/, normalized_rank) or
      Regex.match?(~r/^W([1-5])$/, normalized_rank)
  end

  defp build_remote_accountability_report(session) do
    acked_by =
      session
      |> Map.get(:acked_by, MapSet.new())
      |> MapSet.to_list()
      |> Enum.sort()

    responders = if Enum.empty?(acked_by), do: "None", else: Enum.join(acked_by, ", ")

    """
    [REMOTE ACCOUNTABILITY REPORT]
    ORDER: #{session.order_id}
    GOAL: #{session.goal}
    RESPONDERS: #{length(acked_by)}
    NAMES: #{responders}
    """
    |> String.trim_trailing()
  end

  defp build_task_completion_report(task) do
    """
    [TASK COMPLETION REPORT]
    TASK: #{task.task_id}
    ORDER: #{task.order_id}
    GOAL: #{task.goal}
    SOURCE: #{task.source_channel}
    COMPLETED BY: #{task.completed_by}
    STATUS: #{task.status}
    """
    |> String.trim_trailing()
  end

  defp parse_topic(raw_topic) do
    parts = String.split(raw_topic, ":", parts: 2)

    case parts do
      [channel] ->
        normalized_channel = channel |> to_string() |> String.trim() |> String.upcase()

        if normalized_channel in @allowed_channels do
          {:ok, "DEFAULT", normalized_channel}
        else
          :error
        end

      [unit, channel] ->
        normalized_unit = normalize_unit(unit)
        normalized_channel = channel |> to_string() |> String.trim() |> String.upcase()

        if normalized_channel in @allowed_channels and normalized_unit != "" do
          {:ok, normalized_unit, normalized_channel}
        else
          :error
        end

      _ ->
        :error
    end
  end

  defp normalize_unit(unit) do
    unit
    |> to_string()
    |> String.trim()
    |> String.upcase()
    |> String.replace(~r/[^A-Z0-9_-]/, "_")
  end

  defp build_charlie_instance_id(unit_a, unit_b) do
    [unit_a, unit_b]
    |> Enum.map(&normalize_unit/1)
    |> Enum.sort()
    |> Enum.join("__")
    |> then(&"CCI-#{&1}")
  end

  defp topic_for(_unit, "CHARLIE"), do: "rooms:CHARLIE"
  defp topic_for(unit, channel), do: "rooms:#{normalize_unit(unit)}:#{channel}"

  defp report_destinations(payload) do
    payload
    |> Map.get("destinations", ["LIMA"])
    |> List.wrap()
    |> Enum.map(fn destination ->
      destination
      |> to_string()
      |> String.trim()
      |> String.upcase()
    end)
    |> Enum.filter(&(&1 in ["LIMA", "CHARLIE"]))
    |> case do
      [] -> ["LIMA"]
      destinations -> Enum.uniq(destinations)
    end
  end

  defp broadcast_romeo_report(socket, report_kind, report_id, clean_summary, destinations) do
    Enum.each(destinations, fn destination ->
      payload = %{
        type: "romeo_report",
        report_kind: report_kind,
        report_id: report_id,
        channel: destination,
        user: socket.assigns.user_id,
        unit: socket.assigns.unit,
        text: "[#{report_kind} #{report_id}] #{clean_summary}",
        destinations: destinations,
        timestamp: DateTime.utc_now() |> DateTime.to_unix()
      }

      ReportStore.add_report(payload, socket.assigns.unit)
      PhoenixServerWeb.Endpoint.broadcast!(topic_for(socket.assigns.unit, destination), "incoming", payload)
    end)
  end

  defp push_romeo_report_sent(socket, report_kind, report_id, destinations) do
    push(socket, "incoming", %{
      type: "romeo_report_sent",
      channel: "ROMEO",
      user: "SYSTEM",
      report_kind: report_kind,
      report_id: report_id,
      destinations: destinations,
      timestamp: DateTime.utc_now() |> DateTime.to_unix()
    })
  end

  defp maybe_put_target_individual(payload, "DM", target_individual) do
    Map.put(payload, :target_individual, target_individual)
  end

  defp maybe_put_target_individual(payload, _topic, _target_individual), do: payload

  defp format_report_destinations([destination]), do: destination
  defp format_report_destinations(destinations), do: Enum.join(destinations, " and ")
end
