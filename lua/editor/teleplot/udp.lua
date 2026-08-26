-- The receiving socket. The libuv callback runs off the main loop, so it only
-- hands the datagram over through vim.schedule and touches no Neovim API.

local M = {}

local socket = nil

function M.is_open()
  return socket ~= nil
end

--- Binds the socket. Calling this while it is already bound does nothing, so
--- re-sourcing the configuration cannot bind a second time.
--- @param host string
--- @param port integer
--- @param on_packet fun(packet: string) called on the main loop
--- @return boolean bound
function M.open(host, port, on_packet)
  if socket then
    return true
  end

  local handle = vim.uv.new_udp()
  local bound, err = handle:bind(host, port, { reuseaddr = false })
  if not bound then
    handle:close()
    vim.notify(string.format("teleplot: cannot listen on %s:%d, %s", host, port, err), vim.log.levels.ERROR)
    return false
  end

  handle:recv_start(function(recv_err, data)
    if recv_err then
      vim.schedule(function()
        vim.notify("teleplot: " .. recv_err, vim.log.levels.ERROR)
      end)
      return
    end
    if data then
      vim.schedule(function()
        on_packet(data)
      end)
    end
  end)

  socket = handle
  return true
end

--- Stops reception and releases the socket. Safe to call when not bound.
function M.close()
  if not socket then
    return
  end
  pcall(function()
    socket:recv_stop()
  end)
  if not socket:is_closing() then
    socket:close()
  end
  socket = nil
end

return M
