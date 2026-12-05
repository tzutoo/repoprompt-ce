import { OracleChatPopover } from '../agent/OracleChatPopover';
import { MCPStatusModal } from './MCPStatusModal';
import { NavigationHUDModal } from './NavigationHUDModal';
import { SettingsModal } from './SettingsModal';
import './modals.css';

/**
 * Top-level host mounting floating secondary surfaces and modals:
 * - OracleChatPopover (800px / 1040px multi-lane HTTP Oracle)
 * - NavigationHUDModal (520px, r=18, Cmd/Ctrl+K)
 * - MCPStatusModal (500x500px MCP Dashboard)
 * - SettingsModal (960x700px, 6 sections / 27 tabs)
 */
export function ModalHostSlot() {
  return (
    <>
      <OracleChatPopover />
      <NavigationHUDModal />
      <MCPStatusModal />
      <SettingsModal />
    </>
  );
}
