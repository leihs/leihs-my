require "openssl"

# The my service under test runs with TOTP_SECRET and TOTP_REQUIRED_FOR,
# default admins as in cider-ci/task-components/service.yml.
TOTP_REQUIRED_FOR = ENV["TOTP_REQUIRED_FOR"].presence || "admins"

def totp_code(secret_base32, step = Time.now.to_i / 30)
  alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
  bits = secret_base32.delete(" ").chars.map { |c| alphabet.index(c).to_s(2).rjust(5, "0") }.join
  key = [bits[0, bits.length / 8 * 8]].pack("B*")
  hmac = OpenSSL::HMAC.digest("SHA1", key, [step].pack("Q>"))
  offset = hmac[-1].ord & 0x0f
  format("%06d", (hmac[offset, 4].unpack1("N") & 0x7fffffff) % 1_000_000)
end

def totp_required_for?(user)
  case TOTP_REQUIRED_FOR
  when "all" then true
  when "admins" then user.is_admin
  else false
  end
end

# after the password: completes the TOTP setup and returns the secret
def complete_totp_setup
  expect(page).to have_content "Set up second factor"
  secret = find("code.totp-secret").text
  fill_in "code", with: totp_code(secret)
  click_on "Set up and log in"
  secret
end

# for specs signing in with a password a user who has no TOTP yet
def complete_totp_setup_if_required_for(user)
  complete_totp_setup if totp_required_for?(user)
end
