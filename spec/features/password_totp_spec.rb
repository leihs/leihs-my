require "spec_helper"

# totp_code, complete_totp_setup and TOTP_REQUIRED_FOR: spec/config/totp.rb

class UserTotp < Sequel::Model(:user_totps)
end

def sign_in_with_password(user)
  visit "/"
  fill_in "user", with: user.email
  click_on "Login"
  fill_in "password", with: user.password
  click_on "Continue"
end

def submit_code(code, button: "Confirm")
  fill_in "code", with: code
  click_on button
end

def expect_signed_in(user)
  find(".fa-circle-user").click
  expect(page).to have_content user.lastname
end

def user_totp(user)
  UserTotp.first(user_id: user.id)
end

def user_sessions(user)
  database[:user_sessions].where(user_id: user.id)
end

# sets up TOTP through the UI and returns the secret shown for manual entry
def set_up_totp(user)
  sign_in_with_password(user)
  expect(page).to have_css "img.totp-qr-code"
  secret = complete_totp_setup
  expect_signed_in(user)
  secret
end

feature "Sign in with password and TOTP second factor" do
  if TOTP_REQUIRED_FOR == "none"
    context "TOTP_REQUIRED_FOR=none" do
      scenario "a system admin signs in with the password only" do
        user = FactoryBot.create :system_admin
        sign_in_with_password(user)
        expect_signed_in(user)
        expect(user_totp(user)).to be_nil
      end
    end
  else
    {admin: "an admin", system_admin: "a system admin"}.each do |factory, description|
      context description do
        before :each do
          @user = FactoryBot.create factory
        end

        scenario "sets up TOTP on the first sign-in, then has to enter a code" do
          secret = set_up_totp(@user)
          expect(user_totp(@user).confirmed_at).to be
          expect(user_sessions(@user).count).to be == 1
          click_on "Logout"
          expect(page).to have_content "Login"

          sign_in_with_password(@user)
          expect(page).to have_content "Verification code"
          expect(page).not_to have_css "img.totp-qr-code"
          expect(user_sessions(@user)).to be_empty

          submit_code("000000")
          expect(page).to have_content "Wrong code"
          expect(user_sessions(@user)).to be_empty

          # the next step's code; the current one was used by the setup
          submit_code(totp_code(secret, Time.now.to_i / 30 + 1))
          expect_signed_in(@user)
        end
      end
    end

    context "an admin" do
      before :each do
        @user = FactoryBot.create :admin
      end

      scenario "a wrong code during the setup keeps the secret" do
        sign_in_with_password(@user)
        secret = find("code.totp-secret").text
        submit_code("000000", button: "Set up and log in")
        expect(page).to have_content "Wrong code"
        expect(find("code.totp-secret").text).to be == secret
        expect(user_totp(@user).confirmed_at).to be_nil
        expect(user_sessions(@user)).to be_empty

        submit_code(totp_code(secret), button: "Set up and log in")
        expect_signed_in(@user)
        expect(user_totp(@user).confirmed_at).to be
      end

      scenario "a code can not be used twice" do
        secret = set_up_totp(@user)
        used_step = user_totp(@user).last_used_step
        click_on "Logout"
        expect(page).to have_content "Login"

        sign_in_with_password(@user)
        submit_code(totp_code(secret, used_step))
        expect(page).to have_content "Wrong code"
        expect(user_sessions(@user)).to be_empty
      end

      scenario "five wrong codes lock the second factor for a while" do
        secret = set_up_totp(@user)
        click_on "Logout"
        expect(page).to have_content "Login"

        sign_in_with_password(@user)
        expect(page).to have_content "Verification code"
        (1..4).each do |n|
          submit_code("000000")
          wait_until { user_totp(@user).failed_attempts == n }
        end
        submit_code("000000")
        wait_until { user_totp(@user).locked_until.present? }
        expect(user_totp(@user).locked_until).to be > Time.now
        expect(page).to have_content "Wrong code"

        submit_code(totp_code(secret, Time.now.to_i / 30 + 1))
        expect(page).to have_content "Too many wrong codes"
        expect(user_sessions(@user).count).to be == 0
      end

      scenario "the code step does not sign in without the password step's token" do
        set_up_totp(@user)
        click_on "Logout"
        expect(page).to have_content "Login"

        sign_in_with_password(@user)
        expect(page).to have_content "Verification code"
        page.execute_script("document.querySelector('input[name=token]').value = 'bogus'")
        submit_code("000000")
        expect(page).to have_content "The sign-in has expired"
        expect(user_sessions(@user)).to be_empty
      end
    end

    context "a user without admin rights" do
      before :each do
        # without any admin the app redirects to the initial admin setup
        FactoryBot.create :admin
        @user = FactoryBot.create :user, is_admin: false, is_system_admin: false
      end

      if TOTP_REQUIRED_FOR == "all"
        scenario "has to set up TOTP too (TOTP_REQUIRED_FOR=all)" do
          set_up_totp(@user)
          expect(user_totp(@user).confirmed_at).to be
        end
      else
        scenario "signs in with the password only (TOTP_REQUIRED_FOR=admins)" do
          sign_in_with_password(@user)
          expect_signed_in(@user)
          expect(user_totp(@user)).to be_nil
        end
      end
    end
  end
end
