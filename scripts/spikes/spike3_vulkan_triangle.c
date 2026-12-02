// SPIKE 6.7-5 / M4-precursor: prova a pilha gráfica que o DXVK vai usar —
// SDL2 (janela) + Vulkan (swapchain/present) — no X11, com driver selecionável
// por VK_ICD_FILENAMES (aqui lavapipe em CPU; no celular, Turnip).
// Não usa DXVK ainda: só valida instance->device->surface->swapchain->present.
//
// Build: cc spike3_vulkan_triangle.c -o /tmp/spike3 $(pkg-config --cflags --libs sdl2 vulkan)
// Run:   DISPLAY=:99 VK_ICD_FILENAMES=.../lvp_icd.json /tmp/spike3
#include <SDL2/SDL.h>
#include <SDL2/SDL_vulkan.h>
#include <vulkan/vulkan.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define VK_CHECK(x) do { VkResult _r=(x); if(_r!=VK_SUCCESS){fprintf(stderr,"VK error %d at %s:%d\n",_r,__FILE__,__LINE__);exit(1);} } while(0)

int main(void) {
    if (SDL_Init(SDL_INIT_VIDEO) != 0) { fprintf(stderr,"SDL_Init: %s\n",SDL_GetError()); return 1; }
    SDL_Window *win = SDL_CreateWindow("LemonNative spike3",
        SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, 960, 540,
        SDL_WINDOW_VULKAN | SDL_WINDOW_SHOWN);
    if (!win) { fprintf(stderr,"SDL_CreateWindow: %s\n",SDL_GetError()); return 1; }

    // Instance
    unsigned ne; if(!SDL_Vulkan_GetInstanceExtensions(win,&ne,NULL)){fprintf(stderr,"ext count: %s\n",SDL_GetError());return 1;}
    const char *exts[16]; SDL_Vulkan_GetInstanceExtensions(win,&ne,exts);
    VkApplicationInfo ai={.sType=VK_STRUCTURE_TYPE_APPLICATION_INFO,.apiVersion=VK_API_VERSION_1_1,.pApplicationName="spike3"};
    VkInstanceCreateInfo ici={.sType=VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,.pApplicationInfo=&ai,.enabledExtensionCount=ne,.ppEnabledExtensionNames=exts};
    VkInstance inst; VK_CHECK(vkCreateInstance(&ici,NULL,&inst));

    uint32_t nd=0; vkEnumeratePhysicalDevices(inst,&nd,NULL);
    if(!nd){fprintf(stderr,"no Vulkan device\n");return 1;}
    VkPhysicalDevice devs[8]; vkEnumeratePhysicalDevices(inst,&nd,devs);
    VkPhysicalDevice gpu=devs[0];
    VkPhysicalDeviceProperties props; vkGetPhysicalDeviceProperties(gpu,&props);
    printf("GPU: %s (driver %u, api %u.%u.%u)\n",props.deviceName,props.driverVersion,
        VK_VERSION_MAJOR(props.apiVersion),VK_VERSION_MINOR(props.apiVersion),VK_VERSION_PATCH(props.apiVersion));

    // Queue family that supports graphics + present
    VkSurfaceKHR surf;
    if(!SDL_Vulkan_CreateSurface(win,inst,&surf)){fprintf(stderr,"create surface: %s\n",SDL_GetError());return 1;}

    uint32_t nq=0; vkGetPhysicalDeviceQueueFamilyProperties(gpu,&nq,NULL);
    VkQueueFamilyProperties qp[32]; vkGetPhysicalDeviceQueueFamilyProperties(gpu,&nq,qp);
    uint32_t gf=UINT32_MAX;
    for(uint32_t i=0;i<nq;i++){ VkBool32 p=VK_FALSE; vkGetPhysicalDeviceSurfaceSupportKHR(gpu,i,surf,&p);
        if((qp[i].queueFlags&VK_QUEUE_GRAPHICS_BIT)&&p){gf=i;break;} }
    if(gf==UINT32_MAX){fprintf(stderr,"no graphics+present queue\n");return 1;}

    float prio=1.0f; VkDeviceQueueCreateInfo qci={.sType=VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,.queueFamilyIndex=gf,.queueCount=1,.pQueuePriorities=&prio};
    const char *dexts[]={VK_KHR_SWAPCHAIN_EXTENSION_NAME};
    VkDeviceCreateInfo dci={.sType=VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,.queueCreateInfoCount=1,.pQueueCreateInfos=&qci,.enabledExtensionCount=1,.ppEnabledExtensionNames=dexts};
    VkDevice dev; VK_CHECK(vkCreateDevice(gpu,&dci,NULL,&dev));
    VkQueue q; vkGetDeviceQueue(dev,gf,0,&q);

    // Swapchain
    VkSurfaceCapabilitiesKHR caps; vkGetPhysicalDeviceSurfaceCapabilitiesKHR(gpu,surf,&caps);
    uint32_t nf; vkGetPhysicalDeviceSurfaceFormatsKHR(gpu,surf,&nf,NULL);
    VkSurfaceFormatKHR fmts[16]; vkGetPhysicalDeviceSurfaceFormatsKHR(gpu,surf,&nf,fmts);
    VkSurfaceFormatKHR fmt=fmts[0];
    VkExtent2D ext=caps.currentExtent;
    if(ext.width==UINT32_MAX){ext.width=960;ext.height=540;}
    VkSwapchainCreateInfoKHR scci={.sType=VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,.surface=surf,
        .minImageCount=caps.minImageCount+1,.imageFormat=fmt.format,.imageColorSpace=fmt.colorSpace,
        .imageExtent=ext,.imageArrayLayers=1,.imageUsage=VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
        .imageSharingMode=VK_SHARING_MODE_EXCLUSIVE,.preTransform=caps.currentTransform,
        .compositeAlpha=VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,.presentMode=VK_PRESENT_MODE_FIFO_KHR,.clipped=VK_TRUE};
    VkSwapchainKHR sc; VK_CHECK(vkCreateSwapchainKHR(dev,&scci,NULL,&sc));
    uint32_t ni=0; vkGetSwapchainImagesKHR(dev,sc,&ni,NULL);
    VkImage imgs[8]; vkGetSwapchainImagesKHR(dev,sc,&ni,imgs);
    printf("swapchain: %ux%u, %u images, fmt %d\n",ext.width,ext.height,ni,fmt.format);

    VkImageView views[8];
    for(uint32_t i=0;i<ni;i++){
        VkImageViewCreateInfo vci={.sType=VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,.image=imgs[i],
            .viewType=VK_IMAGE_VIEW_TYPE_2D,.format=fmt.format,
            .subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1}};
        VK_CHECK(vkCreateImageView(dev,&vci,NULL,&views[i]));
    }
    // Render pass: clear only
    VkAttachmentDescription att={.format=fmt.format,.samples=VK_SAMPLE_COUNT_1_BIT,
        .loadOp=VK_ATTACHMENT_LOAD_OP_CLEAR,.storeOp=VK_ATTACHMENT_STORE_OP_STORE,
        .stencilLoadOp=VK_ATTACHMENT_LOAD_OP_DONT_CARE,.stencilStoreOp=VK_ATTACHMENT_STORE_OP_DONT_CARE,
        .initialLayout=VK_IMAGE_LAYOUT_UNDEFINED,.finalLayout=VK_IMAGE_LAYOUT_PRESENT_SRC_KHR};
    VkAttachmentReference ar={0,VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    VkSubpassDescription sp={.pipelineBindPoint=VK_PIPELINE_BIND_POINT_GRAPHICS,.colorAttachmentCount=1,.pColorAttachments=&ar};
    VkRenderPassCreateInfo rpci={.sType=VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO,.attachmentCount=1,.pAttachments=&att,.subpassCount=1,.pSubpasses=&sp};
    VkRenderPass rp; VK_CHECK(vkCreateRenderPass(dev,&rpci,NULL,&rp));
    VkFramebuffer fbs[8];
    for(uint32_t i=0;i<ni;i++){
        VkFramebufferCreateInfo fci={.sType=VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO,.renderPass=rp,
            .attachmentCount=1,.pAttachments=&views[i],.width=ext.width,.height=ext.height,.layers=1};
        VK_CHECK(vkCreateFramebuffer(dev,&fci,NULL,&fbs[i]));
    }
    VkCommandPool cp; VkCommandPoolCreateInfo cpci={.sType=VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,.queueFamilyIndex=gf};
    VK_CHECK(vkCreateCommandPool(dev,&cpci,NULL,&cp));
    VkCommandBuffer cmds[8];
    VkCommandBufferAllocateInfo cai={.sType=VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,.commandPool=cp,.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY,.commandBufferCount=ni};
    VK_CHECK(vkAllocateCommandBuffers(dev,&cai,cmds));
    VkSemaphore si, sp2; VkFence fence;
    VkSemaphoreCreateInfo sci={.sType=VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
    VkFenceCreateInfo fci2={.sType=VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,.flags=VK_FENCE_CREATE_SIGNALED_BIT};
    VK_CHECK(vkCreateSemaphore(dev,&sci,NULL,&si));
    VK_CHECK(vkCreateSemaphore(dev,&sci,NULL,&sp2));
    VK_CHECK(vkCreateFence(dev,&fci2,NULL,&fence));

    printf("rendering... (Ctrl-C para sair)\n"); fflush(stdout);
    int frame=0;
    for(;;){
        SDL_Event e; while(SDL_PollEvent(&e)){ if(e.type==SDL_QUIT) goto done; }
        vkWaitForFences(dev,1,&fence,VK_TRUE,UINT64_MAX);
        vkResetFences(dev,1,&fence);
        uint32_t idx; VkResult ar2=vkAcquireNextImageKHR(dev,sc,UINT64_MAX,si,VK_NULL_HANDLE,&idx);
        if(ar2!=VK_SUCCESS) continue;
        vkResetCommandBuffer(cmds[idx],0);
        VkCommandBufferBeginInfo bi={.sType=VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        vkBeginCommandBuffer(cmds[idx],&bi);
        VkClearValue cv; float t=frame*0.01f;
        cv.color.float32[0]=0.5f+0.5f*SDL_sinf(t); cv.color.float32[1]=0.5f+0.5f*SDL_sinf(t+2.1f);
        cv.color.float32[2]=0.5f+0.5f*SDL_sinf(t+4.2f); cv.color.float32[3]=1.0f;
        VkRenderPassBeginInfo rbi={.sType=VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO,.renderPass=rp,
            .framebuffer=fbs[idx],.renderArea={{0,0},{ext.width,ext.height}},.clearValueCount=1,.pClearValues=&cv};
        vkCmdBeginRenderPass(cmds[idx],&rbi,VK_SUBPASS_CONTENTS_INLINE);
        vkCmdEndRenderPass(cmds[idx]);
        vkEndCommandBuffer(cmds[idx]);
        VkPipelineStageFlags wait=VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
        VkSubmitInfo sub={.sType=VK_STRUCTURE_TYPE_SUBMIT_INFO,.waitSemaphoreCount=1,.pWaitSemaphores=&si,
            .pWaitDstStageMask=&wait,.commandBufferCount=1,.pCommandBuffers=&cmds[idx],
            .signalSemaphoreCount=1,.pSignalSemaphores=&sp2};
        vkQueueSubmit(q,1,&sub,fence);
        VkPresentInfoKHR pi={.sType=VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,.waitSemaphoreCount=1,.pWaitSemaphores=&sp2,
            .swapchainCount=1,.pSwapchains=&sc,.pImageIndices=&idx};
        vkQueuePresentKHR(q,&pi);
        frame++;
    }
done:
    vkDeviceWaitIdle(dev);
    printf("rendered %d frames OK\n",frame);
    return 0;
}
